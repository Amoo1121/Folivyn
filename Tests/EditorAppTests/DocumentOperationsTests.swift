import AppKit
import EditorCore
import XCTest
@testable import EditorApp

final class DocumentOperationsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        folder = folder.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    @MainActor
    private func editedSession() throws -> EditorSession {
        _ = NSApplication.shared
        let file = try DocumentFile.save("first", to: folder.appendingPathComponent("source.txt"), encoding: .utf8)
        let session = EditorSession(file: file)
        session.undoStack.beginUndoGrouping()
        session.textView.insertText("draft ", replacementRange: NSRange(location: 0, length: 0))
        session.undoStack.endUndoGrouping()
        return session
    }

    @MainActor
    func testDraftExportRefusesOriginalOpenAndRedirectedDestinations() async throws {
        let session = try editedSession()
        defer { session.detach() }
        let manager = FileManager.default
        let parent = folder.appendingPathComponent("first", isDirectory: true)
        let moved = folder.appendingPathComponent("moved", isDirectory: true)
        let alias = folder.appendingPathComponent("alias", isDirectory: true)
        try manager.createDirectory(at: parent, withIntermediateDirectories: false)
        try manager.createSymbolicLink(at: alias, withDestinationURL: parent)
        let draft = DraftRecoverySnapshot(documentID: UUID(), generation: 7, text: "🦊\r\n",
            originPath: parent.appendingPathComponent("missing.txt").path, encodingHint: .utf16BigEndianBOM)
        let open = try XCTUnwrap(session.documentURL)
        try manager.removeItem(at: open)
        for url in [open, alias.appendingPathComponent("missing.txt")] {
            XCTAssertThrowsError(try DocumentOperations.prepareExport(draft, to: url, among: [session]))
        }
        let choice = alias.appendingPathComponent("copy.txt")
        let export = try DocumentOperations.prepareExport(draft, to: choice, among: [session])
        XCTAssertEqual(export.url, parent.appendingPathComponent("copy.txt"))
        try manager.moveItem(at: parent, to: moved)
        try manager.createSymbolicLink(at: parent, withDestinationURL: moved)
        XCTAssertThrowsError(try export.write()) {
            XCTAssertEqual($0 as? DocumentFileError, .externalConflict(export.url))
        }
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: moved.path), [])
        try DocumentOperations.prepareExport(draft, to: choice, among: [session]).write()
        let saved = try DocumentFile.read(choice)
        XCTAssertEqual(saved.encoding, draft.encodingHint)
        XCTAssertEqual(saved.text, draft.text)
        XCTAssertTrue(session.dirty)
    }

    @MainActor
    func testAmbiguousFirstScalarKeepsUndoAndBaselineUntilExplicitBOMChoice() async throws {
        _ = NSApplication.shared
        let original = try DocumentFile.save("draft first", to: folder.appendingPathComponent("leading.txt"), encoding: .utf8)
        let session = EditorSession(file: original)
        defer { session.detach() }
        session.undoStack.beginUndoGrouping()
        session.textView.insertText("\u{FEFF}", replacementRange: NSRange(location: 0, length: 0))
        session.undoStack.endUndoGrouping()
        let request = SaveRequest(url: original.url, encoding: .utf8, expectedSnapshot: original.diskSnapshot)
        XCTAssertThrowsError(try DocumentOperations.save(request, for: session, among: [session])) {
            XCTAssertEqual($0 as? DocumentFileError, .ambiguousUTF8Prefix)
        }
        XCTAssertTrue(session.dirty)
        XCTAssertTrue(session.undoStack.canUndo)
        XCTAssertEqual(session.file?.diskSnapshot, original.diskSnapshot)
        XCTAssertEqual(try Data(contentsOf: original.url), Data("draft first".utf8))
        let withMark = SaveRequest(url: original.url, encoding: .utf8BOM, expectedSnapshot: original.diskSnapshot)
        try DocumentOperations.save(withMark, for: session, among: [session])
        XCTAssertFalse(session.dirty)
        XCTAssertEqual(try DocumentFile.read(original.url).text, "\u{FEFF}draft first")
        session.undoStack.undo()
        XCTAssertEqual(session.textView.string, "draft first")
        XCTAssertTrue(session.dirty)
    }

    @MainActor
    func testUTF8SaveFromEditedTextKeepsLiteralBytesAndTheExactLimit() async throws {
        _ = NSApplication.shared
        let limit = DocumentFile.maximumReadBytes
        // The emoji at EOF spans two UTF-16 units and four output bytes.
        // A short buffer must never publish the leading portion as a file.
        let unit = "x中é\u{0}e\u{301}\u{FFFF}\u{10FFFF}\r\n"
        let body = String(repeating: unit, count: 2_048)
        let line = String(repeating: "a", count: 99) + "\n"
        for (encoding, prefix, mark) in [(TextFileEncoding.utf8, "", Data()),
            (.utf8BOM, "\u{FEFF}", Data([0xEF, 0xBB, 0xBF]))] {
            let fixed = prefix + body
            let remaining = limit - mark.count - fixed.utf8.count - 4
            let source = fixed + String(repeating: line, count: remaining / 100)
                + String(repeating: "x", count: remaining % 100)
            let original = try DocumentFile.save(source, to: folder.appendingPathComponent(encoding.rawValue),
                                                 encoding: encoding)
            let session = EditorSession(file: original)
            defer { session.detach() }
            let request = SaveRequest(url: original.url, encoding: encoding, expectedSnapshot: original.diskSnapshot)
            let storage = try XCTUnwrap(session.textView.textStorage)
            storage.replaceCharacters(in: NSRange(location: storage.length, length: 0), with: "y🦊")
            XCTAssertThrowsError(try DocumentOperations.save(request, for: session, among: [session])) { error in
                XCTAssertEqual(error as? DocumentFileError, .tooLarge(actualBytes: Int64(limit + 1), limitBytes: limit))
            }
            XCTAssertTrue(session.dirty)
            XCTAssertEqual(try DocumentFile.snapshotIfPresent(original.url), original.diskSnapshot)
            storage.replaceCharacters(in: NSRange(location: storage.length - 3, length: 1), with: "")
            let saved = try DocumentOperations.save(request, for: session, among: [session])
            XCTAssertFalse(session.dirty)
            XCTAssertEqual(saved.diskSnapshot.byteCount, limit)
            let expected = source + "🦊"
            XCTAssertEqual(try Data(contentsOf: original.url), mark + Data(expected.utf8))
            XCTAssertTrue(try DocumentFile.read(original.url).text.utf16.elementsEqual(expected.utf16))
        }
    }

    @MainActor
    func testConfirmedSaveAsToSelfCannotAdoptExternallyChangedBytes() async throws {
        let session = try editedSession()
        defer { session.detach() }
        let source = try XCTUnwrap(session.file)
        try Data("external".utf8).write(to: source.url, options: .atomic)
        let request = SaveRequest(url: source.url, encoding: .utf8BOM,
                                  expectedSnapshot: try DocumentFile.snapshotIfPresent(source.url))
        XCTAssertThrowsError(try DocumentOperations.save(request, for: session, among: [session])) { error in
            XCTAssertEqual(error as? DocumentFileError, .externalConflict(source.url))
        }
        XCTAssertTrue(session.diskChanged)
        XCTAssertTrue(session.dirty)
        XCTAssertEqual(session.saveEncoding, .utf8)
        XCTAssertEqual(try DocumentFile.read(source.url).text, "external")
        session.undoStack.undo()
        XCTAssertEqual(session.textView.string, "first")
    }

    @MainActor
    func testCopyAndSaveAsHaveDistinctEffectsOnBaselineAndUndo() async throws {
        let session = try editedSession()
        defer { session.detach() }
        let original = try XCTUnwrap(session.file)
        let request = SaveRequest(url: folder.appendingPathComponent("copy.txt"), encoding: .utf8BOM,
                                  expectedSnapshot: nil)
        let copy = try DocumentOperations.save(request, for: session, among: [session], copy: true)
        XCTAssertEqual(copy.text, "draft first")
        XCTAssertEqual(session.file?.url, original.url)
        XCTAssertEqual(session.saveEncoding, .utf8)
        XCTAssertTrue(session.dirty)
        let confirmed = SaveRequest(url: copy.url, encoding: .utf16BigEndianBOM, expectedSnapshot: copy.diskSnapshot)
        try DocumentOperations.save(confirmed, for: session, among: [session])
        XCTAssertFalse(session.dirty)
        XCTAssertEqual(session.file?.url, copy.url)
        XCTAssertEqual(session.saveEncoding, .utf16BigEndianBOM)
        session.undoStack.undo()
        XCTAssertEqual(session.textView.string, "first")
        XCTAssertTrue(session.dirty)
        XCTAssertEqual(try DocumentFile.read(original.url).text, "first")
        XCTAssertEqual(try DocumentFile.read(copy.url).text, "draft first")
    }

    @MainActor
    func testOriginalAnotherTabAndCompetingNamesAreProtected() async throws {
        let session = try editedSession()
        let other = EditorSession(file: try DocumentFile.save("other", to: folder.appendingPathComponent("other"),
                                                               encoding: .utf8))
        defer { session.detach(); other.detach() }
        let sessions = [session, other]
        let original = try XCTUnwrap(session.file)
        let selfCopy = SaveRequest(url: original.url, encoding: .utf8, expectedSnapshot: original.diskSnapshot)
        XCTAssertThrowsError(try DocumentOperations.save(selfCopy, for: session, among: sessions, copy: true)) {
            XCTAssertEqual($0 as? DocumentOperationError, .originalDestination)
        }
        let file = try XCTUnwrap(other.file)
        for copy in [false, true] {
            let request = SaveRequest(url: file.url, encoding: .utf8, expectedSnapshot: file.diskSnapshot)
            XCTAssertThrowsError(try DocumentOperations.save(request, for: session, among: sessions, copy: copy)) {
                XCTAssertEqual($0 as? DocumentOperationError, .openDestination(other.name))
            }
        }
        let competing = SaveRequest(url: folder.appendingPathComponent("competing"), encoding: .utf8, expectedSnapshot: nil)
        try Data("new".utf8).write(to: competing.url)
        XCTAssertThrowsError(try DocumentOperations.save(competing, for: session, among: sessions))
        XCTAssertFalse(session.diskChanged)
        XCTAssertTrue(session.dirty)
        XCTAssertEqual(try DocumentFile.read(competing.url).text, "new")
        XCTAssertEqual(try DocumentFile.read(file.url).text, "other")
        XCTAssertEqual(try DocumentFile.read(original.url).text, "first")
    }

    @MainActor
    func testExportIsAnIndependentSnapshotWithNoSaveSideEffects() async throws {
        let session = try editedSession()
        defer { session.detach() }
        let source = try XCTUnwrap(session.file)
        let originalRevision = session.revision
        let request = SaveRequest(url: folder.appendingPathComponent("export.txt"), encoding: .utf16LittleEndianBOM,
                                  expectedSnapshot: nil)
        let export = try DocumentOperations.prepareExport(request, for: session, among: [session])
        try await Task.detached { try export.write() }.value
        XCTAssertEqual(session.revision, originalRevision)
        XCTAssertEqual(session.file?.url, source.url)
        XCTAssertEqual(session.saveEncoding, .utf8)
        XCTAssertEqual(session.recoveryContent?.text, "draft first")
        XCTAssertTrue(session.dirty)
        session.undoStack.undo()
        XCTAssertFalse(session.dirty)
        XCTAssertEqual(session.textView.string, "first")
        XCTAssertEqual(try DocumentFile.read(source.url).text, "first")
        let exported = try DocumentFile.read(request.url)
        XCTAssertEqual(exported.text, "draft first")
        XCTAssertEqual(exported.encoding, .utf16LittleEndianBOM)
    }

    @MainActor
    func testSaveRecoveryAndExportSnapshotsSurviveSubsequentStorageEdits() async throws {
        let session = try editedSession()
        defer { session.detach() }
        let folder = try XCTUnwrap(self.folder)
        let text = "é\u{212B}🦊" + String(repeating: "a", count: 80_000)
        session.textView.string = text
        let storage = try XCTUnwrap(session.textView.textStorage)
        let draft = try XCTUnwrap(session.recoveryContent)
        let export = try DocumentOperations.prepareExport(.init(url: folder.appendingPathComponent("export"),
            encoding: .utf8, expectedSnapshot: nil), for: session, among: [session])
        let request = SaveRequest(url: folder.appendingPathComponent("saved"), encoding: .utf8, expectedSnapshot: nil)
        let file = try DocumentOperations.save(request, for: session, among: [session])
        XCTAssertFalse(session.dirty)
        storage.replaceCharacters(in: NSRange(location: 1, length: 1), with: "\u{C5}")
        XCTAssertTrue(session.dirty)
        XCTAssertTrue(session.baseline.utf16.elementsEqual(text.utf16))
        XCTAssertTrue(file.text.utf16.elementsEqual(text.utf16))
        XCTAssertTrue(draft.text.utf16.elementsEqual(text.utf16))
        try await Task.detached { try export.write() }.value
        XCTAssertEqual(try Data(contentsOf: file.url), Data(text.utf8))
        XCTAssertEqual(try Data(contentsOf: export.url), Data(text.utf8))
    }

    @MainActor
    func testExportRejectsReplacementConsentPreviewAndDeletedSourceNames() async throws {
        let session = try editedSession()
        let original = try XCTUnwrap(session.file)
        let preview = EditorSession(readOnlyURL: folder.appendingPathComponent("preview"))
        defer { session.detach(); preview.detach() }
        let tabs = [session, preview]
        let other = SaveRequest(url: folder.appendingPathComponent("other"), encoding: .utf8,
                                expectedSnapshot: original.diskSnapshot)
        XCTAssertThrowsError(try DocumentOperations.prepareExport(other, for: session, among: tabs))
        try FileManager.default.removeItem(at: original.url)
        for url in [original.url, try XCTUnwrap(preview.documentURL)] {
            let request = SaveRequest(url: url, encoding: .utf8, expectedSnapshot: nil)
            XCTAssertThrowsError(try DocumentOperations.prepareExport(request, for: session, among: tabs))
            XCTAssertThrowsError(try DocumentOperations.prepareExport(request, for: preview, among: tabs))
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
        XCTAssertTrue(session.dirty)
        XCTAssertTrue(session.undoStack.canUndo)
        for name in ["report.csv", "notes.backup.txt", ".env", "README", "稿件.文本"] {
            let copy = DocumentSavePanel.copyName(name)
            XCTAssertNotEqual(copy, name)
            XCTAssertEqual((copy as NSString).pathExtension, (name as NSString).pathExtension)
        }
    }

    @MainActor
    func testPreviewClosedPendingAndComposingSessionsNeverWrite() async throws {
        let session = try editedSession()
        let preview = EditorSession(readOnlyURL: try XCTUnwrap(session.documentURL))
        defer { session.textView.unmarkText(); session.detach(); preview.detach() }
        let request = SaveRequest(url: folder.appendingPathComponent("missing"), encoding: .utf8, expectedSnapshot: nil)
        XCTAssertThrowsError(try DocumentOperations.save(request, for: preview, among: [preview]))
        XCTAssertThrowsError(try DocumentOperations.save(request, for: session, among: []))
        session.lineEditPending = true
        XCTAssertThrowsError(try DocumentOperations.save(request, for: session, among: [session]))
        session.lineEditPending = false
        session.textView.setMarkedText("拼音", selectedRange: NSRange(location: 2, length: 0),
                                       replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(session.textView.hasMarkedText())
        XCTAssertThrowsError(try DocumentOperations.save(request, for: session, among: [session]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: request.url.path))
    }
}
