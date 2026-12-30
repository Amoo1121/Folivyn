import AppKit
import EditorCore
import XCTest
@testable import EditorApp

final class EditorSessionTests: XCTestCase {
    @MainActor
    func testWorkingCopyNotificationsAreIndependentOfPresentationAndLiveSafetyChecks() throws {
        _ = NSApplication.shared
        let session = EditorSession()
        defer { session.detach() }
        var working = [Bool]()
        var presentation = 0
        session.changed = { [weak session] change in
            switch change {
            case .workingCopy: working.append(session?.needsRecovery == true)
            case .presentation: presentation += 1
            }
        }
        session.languageOverride = .plainText
        XCTAssertEqual(presentation, 1)
        XCTAssertTrue(working.isEmpty)
        session.textView.insertText("abc", replacementRange: .init(location: 0, length: 0))
        XCTAssertEqual(working, [true])
        session.undoStack.undo()
        XCTAssertEqual(working.last, false)
        let count = working.count
        // A storage mutation can precede the text delegate's callback.
        // UI notification coalescing must never authorize a destructive action.
        session.textView.textStorage?.replaceCharacters(in: .init(location: 0, length: 0), with: "z")
        XCTAssertEqual(working.count, count)
        XCTAssertTrue(session.dirty)
        XCTAssertTrue(session.needsRecovery)
        XCTAssertEqual(session.recoveryContent?.text, "z")
    }

    @MainActor
    func testDetachStopsPendingWorkWithoutCallingTheWindow() async throws {
        _ = NSApplication.shared
        let session = EditorSession()
        session.startFileObservation()
        let observer = try XCTUnwrap(session.fileObservation)
        session.changed = { _ in XCTFail("A closed tab must not update the window") }
        session.sourceChanged = { XCTFail("A closed tab must not refresh structured views") }
        session.detach()
        session.detach()
        XCTAssertTrue(observer.isStopped)
        XCTAssertNil(session.fileObservation)
        XCTAssertNil(session.lineRuler.currentIndex)
        XCTAssertNil(session.changed)
        XCTAssertNil(session.sourceChanged)
    }

    @MainActor
    func testDiskCheckReportsRedirectionEvenWhenAnotherFileHasTheSameBytes() async throws {
        _ = NSApplication.shared
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("source.txt")
        let loaded = try DocumentFile.save("original", to: url, encoding: .utf8)
        let session = EditorSession(file: loaded)
        defer { session.detach() }
        let check = try XCTUnwrap(session.beginDiskChangeCheck())
        let other = directory.appendingPathComponent("other.txt")
        try FileManager.default.moveItem(at: url, to: other)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: other)
        session.finishDiskChangeCheck(check, result: try DocumentFile.snapshotIfPresent(url))
        XCTAssertTrue(session.diskChanged)
        XCTAssertEqual(session.file?.url, loaded.url)
        XCTAssertFalse(session.dirty)
    }

    @MainActor
    func testDiskChecksIgnoreOlderResultsThatFinishAfterNewerChecks() async throws {
        _ = NSApplication.shared
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("checked.txt")
        let original = try DocumentFile.save("original", to: url, encoding: .utf8)
        let session = EditorSession(file: original)
        let olderCheck = try XCTUnwrap(session.beginDiskChangeCheck())
        let olderResult = try DocumentFile.snapshotIfPresent(url)

        try Data("external edit".utf8).write(to: url)
        let newerCheck = try XCTUnwrap(session.beginDiskChangeCheck())
        let newerResult = try DocumentFile.snapshotIfPresent(url)
        var acceptedResults = 0
        session.changed = { _ in acceptedResults += 1 }

        // Explicitly reverse completion order; no scheduling or timing is required.
        session.finishDiskChangeCheck(newerCheck, result: newerResult)
        XCTAssertTrue(session.diskChanged)
        session.finishDiskChangeCheck(olderCheck, result: olderResult)
        XCTAssertTrue(session.diskChanged)
        XCTAssertEqual(acceptedResults, 1)
        XCTAssertEqual(session.textView.string, "original")
    }

    @MainActor
    func testRepeatedCheckResultsRefreshTheWindowOnlyWhenTheIndicatorChanges() async throws {
        _ = NSApplication.shared
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("file.txt")
        let original = try DocumentFile.save("hello", to: url, encoding: .utf16BigEndianBOM)
        let session = EditorSession(file: original)
        defer { session.detach() }
        var states: [Bool] = []
        session.changed = { [weak session] _ in states.append(session?.diskChanged == true) }
        for result in [original.diskSnapshot, nil, nil, original.diskSnapshot, original.diskSnapshot] {
            let check = try XCTUnwrap(session.beginDiskChangeCheck())
            session.finishDiskChangeCheck(check, result: result)
        }
        XCTAssertEqual(states, [true, false])
        XCTAssertEqual(session.textView.string, original.text)
        XCTAssertFalse(session.undoStack.canUndo)
    }

    @MainActor
    func testSaveAndReloadInvalidatePendingChecksEvenWithUnchangedBaseline() async throws {
        _ = NSApplication.shared
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("baseline.txt")
        let original = try DocumentFile.save("original", to: url, encoding: .utf8)
        let session = EditorSession(file: original)
        let beforeSave = try XCTUnwrap(session.beginDiskChangeCheck())
        let saved = try DocumentFile.save(original.text, to: url, encoding: original.encoding,
                                         expectedSnapshot: original.diskSnapshot)
        session.acceptSaved(saved)
        session.finishDiskChangeCheck(beforeSave, result: nil)
        XCTAssertFalse(session.diskChanged)

        let beforeReload = try XCTUnwrap(session.beginDiskChangeCheck())
        try Data("temporary external edit".utf8).write(to: url)
        let staleResult = try DocumentFile.snapshotIfPresent(url)
        try Data(original.text.utf8).write(to: url)
        session.reload(try DocumentFile.read(url))
        session.finishDiskChangeCheck(beforeReload, result: staleResult)
        XCTAssertFalse(session.diskChanged)

        let afterReload = try XCTUnwrap(session.beginDiskChangeCheck())
        session.finishDiskChangeCheck(afterReload, result: nil)
        XCTAssertTrue(session.diskChanged, "A current failed read must still report a disk change")
    }

    @MainActor
    func testTabsKeepIndependentUndoAndRedoHistories() async throws {
        _ = NSApplication.shared
        let first = EditorSession()
        let second = EditorSession()
        let firstUndo = try XCTUnwrap(first.textView.undoManager)
        let secondUndo = try XCTUnwrap(second.textView.undoManager)
        XCTAssertFalse(firstUndo === secondUndo)

        try insert("first tab", into: first)
        try insert("second tab", into: second)
        firstUndo.undo()

        XCTAssertEqual(first.textView.string, "")
        XCTAssertFalse(first.dirty)
        XCTAssertEqual(second.textView.string, "second tab")
        XCTAssertTrue(second.dirty)
        XCTAssertTrue(secondUndo.canUndo)

        firstUndo.redo()
        XCTAssertEqual(first.textView.string, "first tab")
        XCTAssertTrue(first.dirty)
        secondUndo.undo()
        XCTAssertEqual(second.textView.string, "")
        XCTAssertEqual(first.textView.string, "first tab")
    }

    @MainActor
    func testReloadAppliesDiskContentsAndClearsOnlyItsOwnUndoHistory() async throws {
        _ = NSApplication.shared
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("reload.txt")
        let original = try DocumentFile.save("original text", to: url, encoding: .utf8)
        let first = EditorSession(file: original)
        let second = EditorSession()
        try insert(" with local changes", into: first)
        try insert("keep this undo", into: second)
        first.diskChanged = true
        first.textView.setSelectedRange(NSRange(location: first.textView.string.utf16.count, length: 0))

        try Data("disk".utf8).write(to: url)
        let diskVersion = try DocumentFile.read(url)
        first.reload(diskVersion)

        XCTAssertEqual(first.textView.string, "disk")
        XCTAssertEqual(first.baseline, "disk")
        XCTAssertEqual(first.file?.diskSnapshot, diskVersion.diskSnapshot)
        XCTAssertFalse(first.dirty)
        XCTAssertFalse(first.diskChanged)
        XCTAssertEqual(first.textView.selectedRange(), NSRange(location: 4, length: 0))
        XCTAssertFalse(first.undoStack.canUndo)
        XCTAssertFalse(first.undoStack.canRedo)
        XCTAssertTrue(second.undoStack.canUndo)
        second.undoStack.undo()
        XCTAssertEqual(second.textView.string, "")
        XCTAssertEqual(first.textView.string, "disk")
    }

    @MainActor
    func testLiteralBaselineHandlesEmptyAndSplitSurrogatesAtChunkEdges() async {
        _ = NSApplication.shared
        for length in [0, 1, 8_191, 8_192, 8_193, 16_383, 16_384] {
            let prefix = String(repeating: "a", count: length)
            let storage = NSTextStorage(string: prefix)
            let saved = SavedText(prefix)
            XCTAssertTrue(saved.matches(storage))
            let text = prefix + "🦊\r\n中"
            storage.mutableString.setString(text)
            XCTAssertFalse(saved.matches(storage))
            let mixed = SavedText(text)
            XCTAssertTrue(mixed.matches(storage))
            storage.mutableString.setString(prefix + "🦉\r\n中")
            XCTAssertFalse(mixed.matches(storage))
            storage.mutableString.setString(prefix + "🦊\r\n苗")
            XCTAssertFalse(mixed.matches(storage))
            storage.mutableString.setString(text)
            XCTAssertTrue(mixed.matches(storage))
        }
    }

    @MainActor
    func testCapturedTextDoesNotFollowTheMutableTextKitString() async throws {
        _ = NSApplication.shared
        for useTextKit2 in [false, true] {
            let view = NSTextView(usingTextLayoutManager: useTextKit2)
            let storage = try XCTUnwrap(view.textStorage)
            for size in [0, 8_191, 1_048_576] {
                let prefix = String(repeating: "x", count: size)
                let source = prefix + "\u{212B}🦊"
                view.string = source
                let before = SavedText(view.string)
                XCTAssertTrue(before.matches(storage))
                storage.replaceCharacters(in: NSRange(location: size, length: 1), with: "\u{C5}")
                XCTAssertFalse(before.matches(storage), "Canonically equivalent replacement at \(size)")
                XCTAssertTrue(before.string.utf16.elementsEqual(source.utf16))
                storage.replaceCharacters(in: NSRange(location: size, length: 1), with: "e\u{301}")
                XCTAssertFalse(before.matches(storage))
                XCTAssertTrue(before.string.utf16.elementsEqual(source.utf16))
                storage.mutableString.setString(source)
                XCTAssertTrue(before.matches(storage))
            }
        }
    }

    @MainActor
    func testDirtySeesSameLengthUnicodeChangesAndImmediateStorageMutations() async throws {
        _ = NSApplication.shared
        let session = EditorSession()
        defer { session.detach() }
        let storage = try XCTUnwrap(session.textView.textStorage)
        let pairs = [("x\u{212B}", "x\u{C5}"), ("a\u{301}\u{327}", "a\u{327}\u{301}")]
        for (original, replacement) in pairs {
            XCTAssertEqual(original, replacement)
            XCTAssertEqual(original.utf16.count, replacement.utf16.count)
            session.baseline = original
            session.textView.string = original
            XCTAssertFalse(session.dirty)
            storage.beginEditing()
            storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: replacement)
            XCTAssertTrue(session.dirty, "Even a pending attributed-string edit must protect the tab")
            storage.endEditing()
            XCTAssertTrue(session.dirty)
            session.baseline = replacement
            XCTAssertFalse(session.dirty)
            storage.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 0, length: 1))
            XCTAssertFalse(session.dirty)
            session.textView.string = original
            XCTAssertTrue(session.dirty)
        }
    }

    @MainActor
    func testCanonicallyEquivalentUnicodeEditIsStillDirty() async throws {
        _ = NSApplication.shared
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let composed = "caf\u{E9}"
        let decomposed = "cafe\u{301}"
        let url = directory.appendingPathComponent("unicode.txt")
        let loaded = try DocumentFile.save(composed, to: url, encoding: .utf8)
        let session = EditorSession(file: loaded)
        XCTAssertFalse(session.dirty)

        try insert(decomposed, into: session,
                   replacing: NSRange(location: 0, length: composed.utf16.count))

        // Swift String equality intentionally treats these spellings as equal.
        // A file editor still has to protect their different on-disk bytes.
        XCTAssertEqual(session.textView.string, composed)
        XCTAssertNotEqual(Array(session.textView.string.utf16), Array(composed.utf16))
        XCTAssertTrue(session.dirty)
        session.undoStack.undo()
        XCTAssertEqual(Array(session.textView.string.utf16), Array(composed.utf16))
        XCTAssertFalse(session.dirty)
    }

    @MainActor
    func testAcceptingSaveAsChangesBaselineAndKeepsUndoAndOriginalFile() async throws {
        _ = NSApplication.shared
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let originalURL = directory.appendingPathComponent("original.txt")
        let destinationURL = directory.appendingPathComponent("copy.txt")
        let original = try DocumentFile.save("original", to: originalURL, encoding: .utf8)
        let session = EditorSession(file: original)
        try insert(" edited", into: session)
        let edited = session.textView.string
        let saved = try DocumentFile.save(edited, to: destinationURL, encoding: .utf8)

        session.acceptSaved(saved)

        XCTAssertEqual(session.file?.url, destinationURL.resolvingSymlinksInPath())
        XCTAssertEqual(session.baseline, edited)
        XCTAssertFalse(session.dirty)
        XCTAssertTrue(session.undoStack.canUndo)
        session.undoStack.undo()
        XCTAssertEqual(session.textView.string, "original")
        XCTAssertTrue(session.dirty)
        XCTAssertEqual(try DocumentFile.read(originalURL).text, "original")
        XCTAssertEqual(try DocumentFile.read(destinationURL).text, edited)
    }

    @MainActor
    private func insert(_ text: String, into session: EditorSession,
                        replacing range: NSRange? = nil) throws {
        let undo = try XCTUnwrap(session.textView.undoManager)
        undo.beginUndoGrouping()
        defer { undo.endUndoGrouping() }
        session.textView.insertText(text, replacementRange:
            range ?? NSRange(location: session.textView.string.utf16.count, length: 0))
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("EditorSessionTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
