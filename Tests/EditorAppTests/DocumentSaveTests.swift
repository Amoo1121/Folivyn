import AppKit
import EditorCore
import XCTest
@testable import EditorApp

final class DocumentSaveTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    @MainActor
    private func edit(_ session: EditorSession, _ text: String) {
        session.undoStack.beginUndoGrouping()
        session.textView.insertText(text, replacementRange: NSRange(location: 0, length: 0))
        session.undoStack.endUndoGrouping()
        session.textView.breakUndoCoalescing()
    }

    @MainActor
    private func edited(_ name: String = "file.py") throws -> EditorSession {
        _ = NSApplication.shared
        let original = try DocumentFile.save("x\r\n", to: folder.appendingPathComponent(name), encoding: .utf8BOM)
        let session = EditorSession(file: original)
        edit(session, "é")
        return session
    }

    @MainActor
    func testSlowWriteLetsEditorChangeWithoutSavingNewerText() async throws {
        let session = try edited()
        let gate = SaveGate()
        defer { gate.release(); session.detach() }
        let url = try XCTUnwrap(session.documentURL)
        XCTAssertTrue(DocumentSave.submit(session, among: [session], writer: gate.writer) { XCTFail("\($0)") })
        let pending = try XCTUnwrap(session.saveRequest)
        try await gate.waitUntilStarted()
        XCTAssertNil(DocumentReload(session))
        XCTAssertFalse(DocumentOperations.isReady(session))
        XCTAssertTrue(DocumentOperations.canCapture(session))
        let duplicate = SaveRequest(url: url, encoding: .utf8BOM, expectedSnapshot: nil)
        XCTAssertThrowsError(try DocumentOperations.save(duplicate, for: session, among: [session])) {
            XCTAssertEqual($0 as? DocumentOperationError, .busy)
        }
        // Simulate a slow drive. The editor and the main run loop can still
        // change the text and selection while the worker is stopped.
        try await Task.sleep(for: .milliseconds(200))
        edit(session, "🐈")
        let selection = session.textView.selectedRange()
        XCTAssertEqual(try DocumentFile.read(url).text, "x\r\n")
        gate.release()
        let success = await pending.finish()
        XCTAssertTrue(success)
        XCTAssertEqual(try DocumentFile.read(url).text, "éx\r\n")
        XCTAssertEqual(session.baseline, "éx\r\n")
        XCTAssertEqual(session.textView.string, "🐈éx\r\n")
        XCTAssertEqual(session.textView.selectedRange(), selection)
        XCTAssertTrue(session.dirty)
        XCTAssertEqual(session.recoveryContent?.text, "🐈éx\r\n")
        session.undoStack.undo()
        XCTAssertFalse(session.dirty)
        XCTAssertNil(session.recoveryContent)
    }

    @MainActor
    func testRepeatedSaveWritesOnlyTheLastRequestedSnapshotAndCloseWaits() async throws {
        let session = try edited()
        let gate = SaveGate()
        defer { gate.release(); session.detach() }
        let url = try XCTUnwrap(session.documentURL)
        var completed = 0
        func save() {
            XCTAssertTrue(DocumentSave.submit(session, among: [session], writer: gate.writer,
                                              finished: { completed += 1 }) { XCTFail("\($0)") })
        }
        save()
        try await gate.waitUntilStarted()
        let pending = DocumentSave.Pending(in: [session])
        XCTAssertFalse(pending.isEmpty)
        edit(session, "1")
        save()
        edit(session, "2")
        save()
        edit(session, "3")
        gate.release()
        let success = await pending.finish()
        XCTAssertTrue(success)
        XCTAssertEqual(completed, 1)
        XCTAssertEqual(gate.attempts, ["éx\r\n", "21éx\r\n"])
        XCTAssertEqual(try DocumentFile.read(url).text, "21éx\r\n")
        XCTAssertEqual(session.textView.string, "321éx\r\n")
        XCTAssertTrue(session.dirty)
        XCTAssertEqual(session.file?.encoding, .utf8BOM)
        XCTAssertNil(session.saveRequest)
        XCTAssertTrue(DocumentOperations.isReady(session))
    }

    @MainActor
    func testUndoToOldBaselineRetainsRecoveryUntilNewBaselineArrives() async throws {
        let session = try edited()
        let gate = SaveGate()
        defer { gate.release(); session.detach() }
        XCTAssertTrue(DocumentSave.submit(session, among: [session], writer: gate.writer) { XCTFail("\($0)") })
        let pending = try XCTUnwrap(session.saveRequest)
        try await gate.waitUntilStarted()
        session.undoStack.undo()
        XCTAssertFalse(session.dirty)
        XCTAssertEqual(session.recoveryContent?.text, "x\r\n")
        gate.release()
        let saved = await pending.finish()
        XCTAssertTrue(saved)
        XCTAssertEqual(session.baseline, "éx\r\n")
        XCTAssertTrue(session.dirty)
        XCTAssertTrue(session.undoStack.canRedo)
        XCTAssertEqual(session.recoveryContent?.text, "x\r\n")
    }

    @MainActor
    func testConflictCancelsQueuedSaveAndMultiTabQuitEvenWhenFailureCompletesFirst() async throws {
        let first = try edited("a.txt"), second = try edited("b.txt")
        let all = [first, second]
        let a = SaveGate(), b = SaveGate()
        defer { a.release(); b.release(); first.detach(); second.detach() }
        var failures = 0
        XCTAssertTrue(DocumentSave.submit(first, among: all, writer: a.writer) { XCTFail("\($0)") })
        XCTAssertTrue(DocumentSave.submit(second, among: all, writer: b.writer) { error in
            guard case DocumentFileError.externalConflict = error else { return XCTFail("\(error)") }
            failures += 1
        })
        try await a.waitUntilStarted()
        try await b.waitUntilStarted()
        let pending = DocumentSave.Pending(in: all)
        let secondWrite = try XCTUnwrap(second.saveRequest)
        edit(second, "later")
        XCTAssertTrue(DocumentSave.submit(second, among: all) { XCTFail("\($0)") })
        let url = try XCTUnwrap(second.documentURL)
        try Data("external".utf8).write(to: url, options: .atomic)
        b.release()
        let secondResult = await secondWrite.finish()
        XCTAssertFalse(secondResult)
        a.release()
        let mayQuit = await pending.finish()
        XCTAssertFalse(mayQuit)
        XCTAssertTrue(second.diskChanged)
        XCTAssertEqual(b.attempts.count, 1)
        XCTAssertEqual(failures, 1)
        XCTAssertTrue(second.dirty)
        XCTAssertEqual(second.textView.string, "lateréx\r\n")
        XCTAssertEqual(try DocumentFile.read(url).text, "external")
        XCTAssertFalse(first.dirty)
        XCTAssertTrue(DocumentSave.Pending(in: all).isEmpty)
    }

    @MainActor
    func testCancellationBeforeWritingDoesNotPublishOrApproveClose() async throws {
        let session = try edited()
        let gate = SaveGate()
        defer { gate.release(); session.detach() }
        let url = try XCTUnwrap(session.documentURL)
        XCTAssertTrue(DocumentSave.submit(session, among: [session], writer: gate.writer) { XCTFail("\($0)") })
        let pending = try XCTUnwrap(session.saveRequest)
        try await gate.waitUntilStarted()
        pending.cancel()
        XCTAssertFalse(DocumentSave.submit(session, among: [session]) { XCTFail("\($0)") })
        gate.release()
        let mayClose = await pending.finish()
        XCTAssertFalse(mayClose)
        XCTAssertNil(session.saveRequest)
        XCTAssertTrue(session.dirty)
        XCTAssertTrue(session.undoStack.canUndo)
        XCTAssertEqual(try DocumentFile.read(url).text, "x\r\n")
        XCTAssertEqual(session.baseline, "x\r\n")
    }

    @MainActor
    func testUnreportedScalarReplacementCannotMutateTheInFlightBaseline() async throws {
        let session = try edited()
        let gate = SaveGate()
        defer { gate.release(); session.detach() }
        XCTAssertTrue(DocumentSave.submit(session, among: [session], writer: gate.writer) { XCTFail("\($0)") })
        let pending = try XCTUnwrap(session.saveRequest)
        try await gate.waitUntilStarted()
        let storage = try XCTUnwrap(session.textView.textStorage)
        storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "e\u{301}")
        let before = Data("éx\r\n".utf8)
        gate.release()
        let saved = await pending.finish()
        XCTAssertTrue(saved)
        XCTAssertTrue(session.dirty)
        XCTAssertEqual(Data(session.baseline.utf8), before)
        XCTAssertEqual(Data(session.textView.string.utf8), Data("e\u{301}x\r\n".utf8))
    }

    @MainActor
    func testPublicationWinsLateCancellationButDoesNotApprovePendingClose() async throws {
        let session = try edited()
        let gate = SaveGate()
        defer { gate.release(); session.detach() }
        XCTAssertTrue(DocumentSave.submit(session, among: [session], writer: { text, file in
            let saved = try DocumentFile.save(text, toConfirmedURL: file.url, encoding: file.encoding,
                                              expectedSnapshot: file.diskSnapshot)
            gate.blockFirstCall(text)
            return saved
        }) { XCTFail("\($0)") })
        let pending = try XCTUnwrap(session.saveRequest)
        try await gate.waitUntilStarted()
        pending.cancel()
        gate.release()
        let mayClose = await pending.finish()
        XCTAssertFalse(mayClose)
        XCTAssertFalse(session.dirty)
        XCTAssertEqual(session.file?.diskSnapshot, try DocumentFile.snapshotIfPresent(XCTUnwrap(session.documentURL)))
        XCTAssertEqual(session.baseline, "éx\r\n")
    }

    @MainActor
    func testUnknownOrComposingSessionCannotStartWrite() throws {
        let session = try edited()
        let other = EditorSession()
        defer { session.detach(); other.detach() }
        XCTAssertFalse(DocumentSave.submit(session, among: [other]) { XCTFail("\($0)") })
        XCTAssertFalse(DocumentSave.submit(other, among: [session, other]) { XCTFail("\($0)") })
        session.textView.setMarkedText("shi", selectedRange: NSRange(location: 1, length: 0),
                                       replacementRange: NSRange(location: 0, length: 0))
        XCTAssertFalse(DocumentSave.submit(session, among: [session]) { XCTFail("\($0)") })
        XCTAssertNil(session.saveRequest)
    }
}

private final class SaveGate: @unchecked Sendable {
    private let lock = NSLock()
    private let gate = DispatchSemaphore(value: 0)
    private var requests: [String] = []
    var attempts: [String] { lock.withLock { requests } }

    func release() { gate.signal() }

    func waitUntilStarted() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while attempts.isEmpty {
            guard ContinuousClock.now < deadline else { throw POSIXError(.ETIMEDOUT) }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func blockFirstCall(_ text: String) {
        let first = lock.withLock {
            requests.append(text)
            return requests.count == 1
        }
        if first { XCTAssertEqual(gate.wait(timeout: .now() + 5), .success) }
    }

    var writer: DocumentSave.Writer {
        { [self] text, original in
            XCTAssertFalse(Thread.isMainThread)
            blockFirstCall(text)
            return try DocumentFile.save(text, toConfirmedURL: original.url, encoding: original.encoding,
                                         expectedSnapshot: original.diskSnapshot)
        }
    }
}
