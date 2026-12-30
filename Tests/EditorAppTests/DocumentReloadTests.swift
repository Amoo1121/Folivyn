import AppKit
import EditorCore
import XCTest
@testable import EditorApp

final class DocumentReloadTests: XCTestCase {
    private var folder: URL!
    private var original: LoadedTextFile!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        original = try DocumentFile.save("before", to: folder.appendingPathComponent("file.txt"), encoding: .utf8)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    @MainActor
    func testExplicitReloadAfterCaseOnlyRenameAdoptsNewSpellingAndSnapshot() async throws {
        _ = NSApplication.shared
        let session = EditorSession(file: original)
        defer { session.detach() }
        session.startFileObservation()
        let renamed = folder.appendingPathComponent("FILE.txt")
        try FileManager.default.moveItem(at: original.url, to: renamed)
        let external = try DocumentFile.save("external", to: renamed, encoding: .utf8BOM, overwriteExternalChanges: true)
        guard FileManager.default.fileExists(atPath: original.url.path) else {
            XCTAssertThrowsError(try FileOpeningDecision.reload(original))
            return
        }
        let request = try XCTUnwrap(DocumentReload(session))
        XCTAssertTrue(request.start(isEligible: { true }) { outcome in
            guard case .applied = outcome else { return XCTFail("Unexpected reload result: \(outcome)") }
        })
        try await waitUntil { session.reloadRequest == nil && session.fileObservation?.isReading == false }
        XCTAssertEqual(session.file?.diskSnapshot, external.diskSnapshot)
        XCTAssertEqual(session.documentURL, external.url)
        XCTAssertEqual(session.fileObservation?.observedURL, external.url)
        XCTAssertEqual(session.textView.string, "external")
        XCTAssertEqual(session.saveEncoding, .utf8BOM)
        XCTAssertFalse(session.diskChanged)
        session.textView.insertText("next ", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(DocumentSave.submit(session, among: [session]) { XCTFail("Unexpected conflict: \($0)") })
        let pending = try XCTUnwrap(session.saveRequest)
        let saved = await pending.finish()
        XCTAssertTrue(saved)
        XCTAssertEqual(try DocumentFile.read(renamed).text, "next external")

        let unrelated = try DocumentFile.save("unrelated", to: folder.appendingPathComponent("other.txt"), encoding: .utf8)
        let savedFile = try XCTUnwrap(session.file)
        try FileManager.default.removeItem(at: renamed)
        try FileManager.default.createSymbolicLink(at: original.url, withDestinationURL: unrelated.url)
        XCTAssertThrowsError(try FileOpeningDecision.reload(savedFile)) {
            XCTAssertEqual($0 as? DocumentFileError, .externalConflict(savedFile.url))
        }
        XCTAssertEqual(try DocumentFile.read(renamed).text, "unrelated")
    }

    @MainActor
    func testReloadKeepsSecondLineStartAfterLongerUnicodeHeader() async throws {
        _ = NSApplication.shared
        let before = "# 保存 🦊\r\n"
        let after = "# external 替换 🦊\r\n"
        let body = "print(\"Folivyn\")\r\n"
        let url = folder.appendingPathComponent("example.py")
        let file = try DocumentFile.save(before + body, to: url, encoding: .utf8BOM)
        let session = EditorSession(file: file)
        defer { session.detach() }
        let request = try XCTUnwrap(DocumentReload(session))
        try Data(("\u{FEFF}" + after + body).utf8).write(to: url, options: .atomic)
        var applied = false
        XCTAssertTrue(request.start(isEligible: { true }) { outcome in
            guard case .applied = outcome else { return XCTFail("Expected a successful reload") }
            applied = true
        })
        // Use the selection at completion, even before the first gutter index is ready.
        session.textView.setSelectedRange(NSRange(location: before.utf16.count, length: 0))
        try await waitUntil { applied }
        XCTAssertEqual(session.textView.selectedRange(), NSRange(location: after.utf16.count, length: 0))
        XCTAssertEqual(session.textView.string, after + body)
        XCTAssertEqual(session.file?.encoding, .utf8BOM)
        XCTAssertEqual(session.lineRuler.displayedRevision, session.revision)
        XCTAssertEqual(session.lineRuler.currentIndex?.range(forLine: 2)?.location, after.utf16.count)
        XCTAssertFalse(session.dirty)
    }

    @MainActor
    func testEqualLengthReplacementUpdatesGutterAndUsesTheLatestMultilineSelection() async throws {
        _ = NSApplication.shared
        let before = "A\n🦊abcd\nxyz"
        let after = "ABC\r\n中ab\nxyz"
        XCTAssertEqual(before.utf16.count, after.utf16.count)
        let url = folder.appendingPathComponent("changed.txt")
        let file = try DocumentFile.save(before, to: url, encoding: .utf8)
        let session = EditorSession(file: file)
        defer { session.detach() }
        try await waitUntil { session.lineRuler.indexForReload != nil }
        try Data(after.utf8).write(to: url, options: .atomic)
        let gate = ReloadGate()
        defer { gate.release() }
        let request = try XCTUnwrap(DocumentReload(session))
        var applied = false
        XCTAssertTrue(request.start(reader: gate.reader, isEligible: { true }) { outcome in
            guard case .applied = outcome else { return XCTFail("Expected a successful reload") }
            applied = true
        })
        try await waitUntil { gate.started }
        session.textView.setSelectedRange((before as NSString).range(of: "abcd\nxy"))
        gate.release()
        try await waitUntil { applied }
        XCTAssertEqual(session.textView.selectedRange(), (after as NSString).range(of: "ab\nxy"))
        XCTAssertEqual(session.lineRuler.currentIndex?.newlineStyle, .mixed)
        XCTAssertTrue(session.goToLine(2))
        XCTAssertEqual(session.textView.selectedRange(), NSRange(location: 5, length: 0))
        XCTAssertFalse(session.dirty)
    }

    @MainActor
    private func edited() -> EditorSession {
        _ = NSApplication.shared
        let session = EditorSession(file: original)
        session.undoStack.beginUndoGrouping()
        session.textView.insertText("é", replacementRange: NSRange(location: 0, length: 0))
        session.undoStack.endUndoGrouping()
        return session
    }

    @MainActor
    func testAcceptedReloadReadsOffMainAppliesLatestSelectionAndClearsOnlyThisHistory() async throws {
        let session = edited()
        let other = edited()
        defer { session.detach(); other.detach() }
        let request = try XCTUnwrap(DocumentReload(session))
        let newText = "abc\nxyz\n"
        try Data(newText.utf8).write(to: original.url)
        var applied = false
        XCTAssertTrue(request.start(reader: { file in
            XCTAssertFalse(Thread.isMainThread)
            return try FileOpeningDecision.reload(file)
        }, isEligible: { true }) { result in
            guard case .applied = result else { return XCTFail("Expected a successful reload") }
            applied = true
        })
        XCTAssertNil(DocumentReload(session))
        let selection = NSRange(location: 2, length: 1)
        session.textView.setSelectedRange(selection)
        try await waitUntil { applied }
        XCTAssertEqual(session.baseline, newText)
        XCTAssertEqual(session.textView.selectedRange(), selection)
        XCTAssertFalse(session.dirty)
        XCTAssertFalse(session.undoStack.canUndo)
        XCTAssertTrue(other.undoStack.canUndo)
        XCTAssertTrue(other.dirty)
        XCTAssertNil(session.reloadRequest)
    }

    @MainActor
    func testEditsSaveAsCloseAndNewerRequestsWinOverNoncooperativeResult() async throws {
        enum Change: CaseIterable { case edit, saveAs, close, newRequest, undo }
        for change in Change.allCases {
            let session = edited()
            let gate = ReloadGate()
            defer { gate.release(); session.detach() }
            let request = try XCTUnwrap(DocumentReload(session))
            XCTAssertTrue(request.start(reader: gate.reader, isEligible: { true }) { _ in
                XCTFail("Late read reached the window after \(change)")
            })
            try await waitUntil { gate.started }
            switch change {
            case .edit:
                session.textView.insertText("文", replacementRange: NSRange(location: 0, length: 0))
            case .saveAs:
                let copy = try DocumentFile.save(session.textView.string, to: folder.appendingPathComponent("copy"),
                                                 encoding: .utf16LittleEndianBOM)
                session.acceptSaved(copy)
            case .close: session.detach()
            case .newRequest:
                request.cancel()
                try Data("latest".utf8).write(to: original.url)
                let next = try XCTUnwrap(DocumentReload(session))
                XCTAssertTrue(next.start(isEligible: { true }) { outcome in
                    guard case .applied = outcome else { return XCTFail("New reload did not apply") }
                })
                try await waitUntil { session.textView.string == "latest" }
            case .undo: session.undoStack.undo()
            }
            XCTAssertTrue(request.cancelled)
            let text = session.textView.string
            let snapshot = session.file?.diskSnapshot
            let dirty = session.dirty
            let canUndo = session.undoStack.canUndo
            gate.release()
            try await waitUntil { gate.finished }
            try await Task.sleep(for: .milliseconds(20))
            XCTAssertNil(session.reloadRequest)
            XCTAssertEqual(session.textView.string, text)
            XCTAssertEqual(session.file?.diskSnapshot, snapshot)
            XCTAssertEqual(session.dirty, dirty)
            XCTAssertEqual(session.undoStack.canUndo, canUndo)
        }
    }

    @MainActor
    func testUnreportedCanonicalEditAndLossOfEligibilityCannotUseOldConfirmation() async throws {
        for change in 0..<3 {
            let session = edited()
            let gate = ReloadGate()
            defer { gate.release(); session.detach() }
            let request = try XCTUnwrap(DocumentReload(session))
            var eligible = true
            XCTAssertTrue(request.start(reader: gate.reader, isEligible: { eligible }) { _ in
                XCTFail("A stale confirmation was accepted")
            })
            try await waitUntil { gate.started }
            switch change {
            case 0:
                let prior = session.revision
                session.textView.textStorage?.replaceCharacters(in: NSRange(location: 0, length: 1), with: "e\u{301}")
                XCTAssertEqual(session.revision, prior)
            case 1: eligible = false
            default: session.lineEditPending = true
            }
            let exact = Array(session.textView.string.utf16)
            gate.release()
            try await waitUntil { session.reloadRequest == nil }
            XCTAssertEqual(Array(session.textView.string.utf16), exact)
            XCTAssertTrue(session.dirty)
            XCTAssertTrue(session.undoStack.canUndo)
        }
    }

    @MainActor
    func testMarkedInputOrAnEditDuringConfirmationPreventsStarting() throws {
        let session = edited()
        defer { session.detach() }
        let before = try XCTUnwrap(DocumentReload(session))
        session.textView.insertText("1", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertFalse(before.start(isEligible: { true }) { _ in XCTFail("Should not start") })
        session.textView.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0),
                                       replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertNil(DocumentReload(session))
        XCTAssertTrue(session.textView.hasMarkedText())
        XCTAssertTrue(session.textView.string.contains("zhong"))
    }

    @MainActor
    func testBinaryMissingAndRedirectedFilesLeaveConfirmedDraftIntact() async throws {
        let session = edited()
        defer { session.detach() }
        let sibling = folder.appendingPathComponent("other")
        try Data("redirected".utf8).write(to: sibling)
        for i in 0..<3 {
            switch i {
            case 0: try Data([0,1,2]).write(to: original.url)
            case 1: try FileManager.default.removeItem(at: original.url)
            default: try FileManager.default.createSymbolicLink(at: original.url, withDestinationURL: sibling)
            }
            let request = try XCTUnwrap(DocumentReload(session))
            var finished = false
            XCTAssertTrue(request.start(isEligible: { true }) { result in
                switch (i, result) {
                case (0, .needsPreview), (1, .failed), (2, .failed): break
                default: XCTFail("Unexpected outcome \(result)")
                }
                finished = true
            })
            try await waitUntil { finished }
            XCTAssertEqual(session.textView.string, "ébefore")
            XCTAssertEqual(session.file?.diskSnapshot, original.diskSnapshot)
            XCTAssertTrue(session.dirty)
            XCTAssertTrue(session.undoStack.canUndo)
        }
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(4))
        while !condition() {
            guard ContinuousClock.now < end else { throw CocoaError(.fileReadUnknown) }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

private final class ReloadGate: @unchecked Sendable {
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var state = 0
    var started: Bool { lock.withLock { state > 0 } }
    var finished: Bool { lock.withLock { state > 1 } }
    func release() { semaphore.signal() }

    var reader: DocumentReload.Reader {
        { [self] original in
            let result = try FileOpeningDecision.reload(original)
            lock.withLock { state = 1 }
            XCTAssertEqual(semaphore.wait(timeout: .now() + 5), .success)
            lock.withLock { state = 2 }
            return result
        }
    }
}
