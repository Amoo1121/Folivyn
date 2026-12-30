#if FOLIVYN_BENCHMARKS
import AppKit
import EditorCore
@testable import EditorUI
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

    private func report(_ name: String, _ samples: [Double]) {
        let durations = samples.sorted()
        let count = durations.count
        func value(_ percentile: Double) -> String {
            let index = Int(ceil(percentile * Double(count))) - 1
            return String(format: "%.3f", durations[index])
        }
        print("BENCH \(name) n=\(count) ms p50=\(value(0.5)) p95=\(value(0.95)) max=\(value(1))")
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
        report(name, durations)
    }

    func testFileIO() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let limit = DocumentFile.maximumReadBytes
        for encoding in [TextFileEncoding.utf8, .utf16LittleEndianBOM, .utf16BigEndianBOM] {
            let file = folder.appendingPathComponent(encoding.rawValue)
            let units = encoding == .utf8 ? limit : (limit - 2) / 2
            let text = String(repeating: encoding == .utf8 ? "abc\n" : "中🦊\n", count: units / 4)
                + String(repeating: "x", count: units % 4)
            let first = try DocumentFile.save(text, to: file, encoding: encoding)
            XCTAssertEqual(first.diskSnapshot.byteCount, limit)
            // Save to the same path. This includes output encoding, input
            // validation and both digests, without 90 repeated disk writes.
            try sample("unchanged-save-\(encoding.rawValue)") { _ in
                let saved = try DocumentFile.save(text, to: file, encoding: encoding, expectedSnapshot: first.diskSnapshot)
                XCTAssertEqual(saved.diskSnapshot, first.diskSnapshot)
            }
            try sample("read-\(encoding.rawValue)") { _ in
                let loaded = try DocumentFile.read(file)
                XCTAssertEqual(loaded.diskSnapshot, first.diskSnapshot)
            }
            try sample("snapshot-\(encoding.rawValue)") { _ in
                let snapshot = try DocumentFile.snapshotIfPresent(file)
                XCTAssertEqual(snapshot, first.diskSnapshot)
            }
            XCTAssertTrue(try DocumentFile.read(file).text.utf16.elementsEqual(text.utf16))
        }
    }

    /// Time an actual replacement and the save callbacks on a private file.
    /// Never edit a supplied fixture, even in the opt-in benchmark target.
    func testChangedSave() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let documents = DocumentTabs()
        let app = EditorApplication()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = EditorWindowContent(documents: documents, target: app)
        window.contentView = content
        for (name, size, encoding) in [("1m", 1_024 * 1_024, TextFileEncoding.utf8),
                                       ("10m", DocumentFile.maximumReadBytes, .utf8),
                                       ("10m-le", DocumentFile.maximumReadBytes, .utf16LittleEndianBOM)] {
            let units = encoding == .utf8 ? size : (size - 2) / 2
            let line = String(repeating: encoding == .utf8 ? "abc" : "中🦊", count: 33) + "\n"
            let initial = String(repeating: line, count: units / 100) + String(repeating: "x", count: units % 100)
            let original = try DocumentFile.save(initial, to: folder.appendingPathComponent("\(name).txt"),
                                                 encoding: encoding)
            let session = EditorSession(file: original)
            defer { documents.remove(session) }
            documents.add(session)
            session.changed = { content.refresh(session, in: documents, recoveryUnavailable: false) }
            var unsaved = false
            session.recoveryChanged = { unsaved = session.dirty }
            var saves: [Double] = [], captures: [Double] = []
            for index in 0..<30 {
                try autoreleasepool {
                    let file = try XCTUnwrap(session.file)
                    let start = DispatchTime.now().uptimeNanoseconds
                    let choice = try SaveDestinationChoice(capturing: file.url)
                    captures.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                    XCTAssertEqual(choice.expectedSnapshot, file.diskSnapshot)
                    session.undoStack.beginUndoGrouping()
                    session.textView.insertText(index.isMultiple(of: 2) ? "0" : "1",
                                                replacementRange: NSRange(location: units - 1, length: 1))
                    session.undoStack.endUndoGrouping()
                    XCTAssertTrue(unsaved)
                    let request = SaveRequest(url: file.url, encoding: encoding, expectedSnapshot: file.diskSnapshot)
                    let before = DispatchTime.now().uptimeNanoseconds
                    let result = try DocumentOperations.save(request, for: session, among: documents.sessions)
                    saves.append(Double(DispatchTime.now().uptimeNanoseconds - before) / 1_000_000)
                    XCTAssertFalse(unsaved)
                    XCTAssertFalse(window.isDocumentEdited)
                    XCTAssertEqual(result.diskSnapshot.byteCount, size)
                    XCTAssertNotEqual(result.diskSnapshot, file.diskSnapshot)
                }
            }
            let readBack = try DocumentFile.read(original.url)
            XCTAssertTrue(readBack.text.utf16.elementsEqual(session.textView.string.utf16))
            XCTAssertEqual(readBack.diskSnapshot, session.file?.diskSnapshot)
            report("destination-\(name)", captures)
            report("changed-save-\(name)", saves)
        }
    }

    func testOpenAndDraw() async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let tabs = NSTabView()
        window.contentView = tabs
        let bitmap = try XCTUnwrap(tabs.bitmapImageRepForCachingDisplay(in: tabs.bounds))
        let environment = ProcessInfo.processInfo.environment
        let runs = min(max(1, Int(environment["FOLIVYN_BENCHMARK_COUNT"] ?? "") ?? 30), 100)
        let standard = ["source-1048576.py", "table-5m.csv", "tree-1m.json", "log-100m.log"]
        let stress = ["single-1m.json", "single-10m.txt"]
        let names = environment["FOLIVYN_BENCHMARK_FILE"].map { [$0] } ?? standard
        for name in names {
            guard standard.contains(name) || stress.contains(name) else {
                return XCTFail("Unknown fixture \(name)")
            }
            let url = try fixture(name)
            var prepare: [Double] = [], ready: [Double] = [], painted: [Double] = []
            for _ in 0..<runs {
                let start = DispatchTime.now().uptimeNanoseconds
                func elapsed() -> Double { Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000 }
                let session = try FileOpeningDecision.open(url).makeSession()
                defer {
                    session.detach()
                    tabs.removeTabViewItem(session.item)
                }
                let presentation = try XCTUnwrap(session.presentation)
                switch name {
                case "table-5m.csv": XCTAssertEqual(presentation.kind, .csv)
                case "tree-1m.json", "single-1m.json": XCTAssertEqual(presentation.kind, .json)
                case "log-100m.log", "single-10m.txt": XCTAssertEqual(presentation.kind, .preview)
                default: XCTAssertEqual(presentation.kind, .text)
                }
                tabs.addTabViewItem(session.item)
                window.makeFirstResponder(presentation.preferredResponder)
                tabs.layoutSubtreeIfNeeded()
                prepare.append(elapsed())
                while presentation.csv?.state == .loading ||
                        (presentation.json != nil && presentation.json?.displayedRevision == nil) ||
                        presentation.preview?.state == .idle || presentation.preview?.state == .loading {
                    if elapsed() > 10_000 { return XCTFail("Timeout waiting for \(name)") }
                    try await Task.sleep(for: .milliseconds(1))
                }
                ready.append(elapsed())
                if let csv = presentation.csv { XCTAssertEqual(csv.parsed?.document.records.count, 40_960) }
                if let json = presentation.json {
                    XCTAssertEqual(json.structure?.nodeCount, name == "tree-1m.json" ? 65_537 : 2)
                }
                if let preview = presentation.preview { XCTAssertEqual(preview.preview?.truncated, true) }
                autoreleasepool {
                    tabs.layoutSubtreeIfNeeded()
                    tabs.cacheDisplay(in: tabs.bounds, to: bitmap)
                }
                painted.append(elapsed())
                XCTAssertFalse(session.dirty)
                try await Task.sleep(for: .milliseconds(10))
            }
            report(name + "-prepare", prepare)
            report(name + "-ready", ready)
            report(name + "-offscreen", painted)
        }
    }

    func testDenseColoring() async throws {
        _ = NSApplication.shared
        let view = NSTextView(usingTextLayoutManager: true)
        view.isRichText = false
        view.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        let syntax = SyntaxHighlighter()
        defer { syntax.cancel() }
        for count in [4_000, 8_000, 16_000, 32_000, 100_000] {
            let line = String(repeating: "0,", count: 50) + "\n"
            let text = String(repeating: line, count: count / 50)
            let tokens = SyntaxScanner.tokens(in: text, language: .json, limit: count)
            XCTAssertEqual(tokens.count, count)
            sample("color-\(count)", count: 30) { _ in
                view.string = text
                syntax.apply(tokens, to: view)
            }
        }
    }

    func testReloadSnapshots() async throws {
        _ = NSApplication.shared
        let file = try DocumentFile.read(fixture("ordinary-10m.py"))
        let session = EditorSession(file: file)
        defer { session.detach() }
        XCTAssertEqual(file.diskSnapshot.byteCount, 10 * 1_024 * 1_024)
        sample("reload-confirmation-snapshot") { _ in
            let confirmation = DocumentReload(session)
            XCTAssertNotNil(confirmation)
            confirmation?.cancel()
        }
        let storage = try XCTUnwrap(session.textView.textStorage)
        let lastUnit = storage.length - 1
        let lastCharacter = storage.mutableString.substring(from: lastUnit)
        sample("snapshot-and-first-storage-write") { index in
            let snapshot = SavedText(session.textView.string)
            storage.replaceCharacters(in: NSRange(location: lastUnit, length: 1),
                                      with: index.isMultiple(of: 2) ? "x" : "y")
            withExtendedLifetime(snapshot) {}
        }
        storage.replaceCharacters(in: NSRange(location: lastUnit, length: 1), with: lastCharacter)
        XCTAssertFalse(session.dirty)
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
