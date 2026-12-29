import AppKit
import EditorCore
import XCTest
@testable import EditorApp

final class DocumentOpenQueueTests: XCTestCase {
    private var directory: URL!
    private var first: URL!
    private var second: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        first = try DocumentFile.save("first", to: directory.appendingPathComponent("one.txt"), encoding: .utf8).url
        second = try DocumentFile.save("second", to: directory.appendingPathComponent("two.txt"), encoding: .utf8).url
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    @MainActor
    func testSerialReadsOffMainPreserveBatchOrderAndReuseLiveTabs() async throws {
        _ = NSApplication.shared
        let alias = directory.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: first)
        let gate = OpenGate()
        let queue = DocumentOpenQueue(reader: gate.read)
        var tabs: [EditorSession] = []
        var selected: EditorSession?
        var visits: [URL] = []
        var completions: [DocumentOpenQueue.Outcome] = []
        var progress: [URL?] = []
        defer {
            gate.release()
            queue.cancel()
            for tab in tabs { tab.detach() }
        }
        queue.progressChanged = { [weak queue] in progress.append(queue?.reading) }
        queue.current = { selected }
        queue.showExisting = { url, select in
            guard let tab = tabs.first(where: { $0.documentURL == url }) else { return false }
            XCTAssertTrue(select)
            visits.append(url)
            selected = tab
            return true
        }
        queue.showNew = { result, select in
            XCTAssertTrue(select)
            let tab = result.makeSession()
            tabs.append(tab)
            selected = tab
            visits.append(result.url)
        }
        queue.enqueue([first, second]) { completions.append($0) }
        try await waitUntil { gate.hasStarted }
        XCTAssertEqual(queue.reading, first)
        queue.enqueue([alias]) { completions.append($0) }
        XCTAssertTrue(tabs.isEmpty)
        gate.release()
        try await waitUntil { completions.count == 2 }
        XCTAssertEqual(completions, [.success, .success])
        XCTAssertEqual(gate.calls, [first, second])
        XCTAssertEqual(visits, [first, second, first])
        XCTAssertEqual(tabs.count, 2)
        XCTAssertTrue(selected === tabs.first)
        XCTAssertEqual(progress, [first, second, alias, nil])
    }

    @MainActor
    func testTypingDuringOpenDoesNotLoseFocusOrDropTheLaunchTab() async throws {
        _ = NSApplication.shared
        let launch = EditorSession()
        let gate = OpenGate()
        let queue = DocumentOpenQueue(reader: gate.read)
        defer { gate.release(); queue.cancel(); launch.detach() }
        var selected: [Bool] = []
        queue.current = { launch }
        queue.showNew = { _, select in selected.append(select) }
        queue.enqueue([first, second])
        try await waitUntil { gate.hasStarted }
        launch.undoStack.beginUndoGrouping()
        launch.textView.insertText("输入 🦊", replacementRange: NSRange(location: 0, length: 0))
        launch.undoStack.endUndoGrouping()
        gate.release()
        try await waitUntil { selected.count == 2 }
        XCTAssertEqual(selected, [false, false])
        XCTAssertEqual(launch.textView.string, "输入 🦊")
        XCTAssertTrue(launch.dirty)
        launch.undoStack.undo()
        XCTAssertFalse(launch.dirty)
    }

    @MainActor
    func testReselectingTheOriginalTabWhileLoadingDoesNotTransferFocus() async throws {
        _ = NSApplication.shared
        let session = EditorSession()
        let gate = OpenGate()
        let queue = DocumentOpenQueue(reader: gate.read)
        defer { gate.release(); queue.cancel(); session.detach() }
        var selection: Bool?
        queue.current = { session }
        queue.showNew = { _, select in selection = select }
        queue.enqueue([first])
        try await waitUntil { gate.hasStarted }
        queue.keepCurrentFocus()
        gate.release()
        try await waitUntil { selection != nil }
        XCTAssertEqual(selection, false)
    }

    @MainActor
    func testTabSwitchMarkedTextAndSelectionChangesRelinquishFocus() async throws {
        _ = NSApplication.shared
        let current = EditorSession(file: try DocumentFile.read(first))
        let other = EditorSession()
        defer { current.detach(); other.detach() }
        let anchor = DocumentOpenQueue.Focus(current)
        XCTAssertTrue(anchor.allowsSelection(current))
        XCTAssertFalse(anchor.allowsSelection(other))
        current.textView.setSelectedRange(NSRange(location: 1, length: 0))
        XCTAssertFalse(anchor.allowsSelection(current))
        current.textView.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0),
                                       replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(current.textView.hasMarkedText())
        XCTAssertFalse(DocumentOpenQueue.Focus(current).allowsSelection(current))
    }

    @MainActor
    func testSaveAsDuringReadPreventsDuplicateWritableTabAndWaitsForSheet() async throws {
        _ = NSApplication.shared
        let gate = OpenGate()
        let queue = DocumentOpenQueue(reader: gate.read)
        let session = EditorSession()
        defer { gate.release(); queue.cancel(); session.detach() }
        var sheet = false
        var existing = 0
        queue.current = { session }
        queue.canPresent = { !sheet }
        queue.showExisting = { url, _ in
            guard session.documentURL == url else { return false }
            existing += 1
            return true
        }
        queue.showNew = { _, _ in XCTFail("The URL is now open") }
        var reply: DocumentOpenQueue.Outcome?
        queue.enqueue([first]) { reply = $0 }
        try await waitUntil { gate.hasStarted }
        sheet = true
        let old = try DocumentFile.read(first)
        session.textView.string = "newer"
        session.acceptSaved(try DocumentFile.save("newer", to: first, encoding: .utf8, expectedSnapshot: old.diskSnapshot))
        gate.release()
        try await waitUntil { gate.hasFinished }
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(existing, 0)
        XCTAssertNil(reply)
        sheet = false
        try await waitUntil { reply != nil }
        XCTAssertEqual(reply, .success)
        XCTAssertEqual(existing, 1)
        XCTAssertEqual(session.textView.string, "newer")
        XCTAssertFalse(session.dirty)
    }

    @MainActor
    func testImportMakesAnIndependentCopyAndDoesNotChangeTheNextOrdinaryOpen() async throws {
        _ = NSApplication.shared
        let queue = DocumentOpenQueue()
        let input = directory.appendingPathComponent("legacy.csv")
        try Data([0xD6, 0xD0, 0xCE, 0xC4]).write(to: input)
        let canonical = try LocalDocumentURL.resolve(input)
        let existing = EditorSession(readOnlyURL: canonical)
        var imported: EditorSession?
        defer { queue.cancel(); existing.detach(); imported?.detach() }
        queue.current = { existing }
        var visits = [URL]()
        var outcomes = [DocumentOpenQueue.Outcome]()
        queue.showExisting = { url, _ in
            visits.append(url)
            return url == canonical
        }
        queue.showNew = { decision, selected in
            XCTAssertTrue(selected)
            imported = decision.makeSession()
        }
        queue.showFailure = { XCTFail("Unexpected \($0)") }
        queue.enqueue([input], importingAs: .gbk) { outcomes.append($0) }
        queue.enqueue([input]) { outcomes.append($0) }
        try await waitUntil { outcomes.count == 2 }
        XCTAssertEqual(outcomes, [.success, .success])
        XCTAssertEqual(visits, [canonical])
        XCTAssertEqual(imported?.textView.string, "中文")
        XCTAssertNil(imported?.documentURL)
        XCTAssertTrue(existing.isReadOnly)
        XCTAssertEqual(existing.documentURL, canonical)
    }

    @MainActor
    func testCancellationCompletesPendingRequestsOnceAndIgnoresNoncooperativeRead() async throws {
        let gate = OpenGate()
        let queue = DocumentOpenQueue(reader: gate.read)
        defer { gate.release(); queue.cancel() }
        var outcomes: [DocumentOpenQueue.Outcome] = []
        queue.showNew = { _, _ in XCTFail("Cancelled result reached the window") }
        queue.showFailure = { _ in XCTFail("Cancelled result presented an error") }
        queue.enqueue([first]) { outcomes.append($0) }
        queue.enqueue([second]) { outcomes.append($0) }
        try await waitUntil { gate.hasStarted }
        queue.cancel()
        XCTAssertNil(queue.reading)
        gate.release()
        try await waitUntil { gate.hasFinished }
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(outcomes, [.cancelled, .cancelled])
        XCTAssertEqual(gate.calls, [first])
        XCTAssertNil(queue.reading)
    }

    @MainActor
    func testPartialFailureAndSubsequentRequestsAreReportedSeparately() async throws {
        let queue = DocumentOpenQueue()
        defer { queue.cancel() }
        var outcomes: [DocumentOpenQueue.Outcome] = []
        var opened: [URL] = []
        var errors = 0
        queue.showFailure = { _ in errors += 1 }
        queue.showNew = { result, _ in opened.append(result.url) }
        queue.enqueue([directory.appendingPathComponent("missing"), first]) { outcomes.append($0) }
        queue.enqueue([second]) { outcomes.append($0) }
        try await waitUntil { outcomes.count == 2 }
        XCTAssertEqual(outcomes, [.failure, .success])
        XCTAssertEqual(errors, 1)
        XCTAssertEqual(opened, [first, second])
    }

    @MainActor
    private func waitUntil(_ check: () -> Bool) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(3))
        while !check() {
            guard ContinuousClock.now < end else { throw CocoaError(.fileReadUnknown) }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

private final class OpenGate: @unchecked Sendable {
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var urls: [URL] = []
    private var finished = false
    var hasStarted: Bool { lock.withLock { !urls.isEmpty } }
    var hasFinished: Bool { lock.withLock { finished } }
    var calls: [URL] { lock.withLock { urls } }
    func release() { semaphore.signal() }

    var read: DocumentOpenQueue.Reader {
        { [self] url in
            XCTAssertFalse(Thread.isMainThread)
            let file = try FileOpeningDecision.open(url)
            let first = lock.withLock { urls.append(url); return urls.count == 1 }
            if first { XCTAssertEqual(semaphore.wait(timeout: .now() + 5), .success) }
            lock.withLock { finished = true }
            return file
        }
    }
}
