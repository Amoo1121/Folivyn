import AppKit
import EditorCore
import XCTest
@testable import EditorApp

final class ImportedSessionTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        folder = folder.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    @MainActor
    func testChineseCSVIsIndependentUsesSourceUndoAndNeverReplacesInput() async throws {
        _ = NSApplication.shared
        let input = folder.appendingPathComponent("legacy.csv")
        let bytes = Data([0xD6, 0xD0, 0xCE, 0xC4]) + Data(",00123\r\n".utf8)
        try bytes.write(to: input)
        let session = try FileOpeningDecision.importCopy(input, as: .gbk).makeSession()
        defer { session.detach() }
        XCTAssertTrue(session.dirty)
        XCTAssertTrue(session.requiresNewFile)
        XCTAssertEqual(session.saveEncoding, .utf8)
        XCTAssertEqual(session.importEncoding, .gbk)
        XCTAssertNil(session.documentURL)
        XCTAssertNil(session.file)
        XCTAssertNil(session.beginDiskChangeCheck())
        XCTAssertNil(DocumentReload(session))
        XCTAssertEqual(session.presentation?.kind, .csv)
        XCTAssertEqual(session.textView.string, "中文,00123\r\n")
        XCTAssertFalse(session.undoStack.canUndo)
        let table = try CSVDocument.parse(session.textView.string, delimiter: .comma)
        let edit = try table.replacement(row: 0, column: 1, value: "00124")
        XCTAssertTrue(session.replaceSource(in: edit.range, expected: edit.expectedSource,
            with: edit.escapedReplacement, revision: session.revision, actionName: "Edit Cell"))
        XCTAssertEqual(session.textView.string, "中文,00124\r\n")
        session.undoStack.undo()
        XCTAssertEqual(session.textView.string, "中文,00123\r\n")
        XCTAssertTrue(session.dirty)

        let overwrite = SaveRequest(url: input, encoding: .utf8, expectedSnapshot: try DocumentFile.snapshotIfPresent(input))
        XCTAssertThrowsError(try DocumentOperations.save(overwrite, for: session, among: [session])) {
            XCTAssertEqual($0 as? DocumentOperationError, .originalDestination)
        }
        XCTAssertEqual(try Data(contentsOf: input), bytes)
        XCTAssertTrue(session.dirty)
        let target = folder.appendingPathComponent("utf8.csv")
        let request = SaveRequest(url: target, encoding: session.saveEncoding, expectedSnapshot: nil)
        let saved = try DocumentOperations.save(request, for: session, among: [session])
        XCTAssertEqual(try Data(contentsOf: target), Data("中文,00123\r\n".utf8))
        XCTAssertEqual(saved.url, target)
        XCTAssertEqual(session.documentURL, target)
        XCTAssertFalse(session.requiresNewFile)
        XCTAssertFalse(session.dirty)
        XCTAssertNil(session.importEncoding)
        XCTAssertNotNil(DocumentReload(session))
        XCTAssertEqual(try Data(contentsOf: input), bytes)
    }

    @MainActor
    func testIndependentJSONDraftRetainsStructureAndDoesNotAdoptAnExistingFileOnRecovery() async throws {
        _ = NSApplication.shared
        let input = folder.appendingPathComponent("config.json")
        let source = "{\"中文\":12345678901234567890,\"中文\":\"🦊\"}\r\n"
        try XCTUnwrap(source.data(using: .utf16LittleEndian)).write(to: input)
        let imported = try FileOpeningDecision.importCopy(input, as: .utf16LittleEndian).makeSession()
        defer { imported.detach() }
        XCTAssertEqual(imported.presentation?.kind, .json)
        let draft = try XCTUnwrap(imported.recoveryContent)
        XCTAssertEqual(draft.text, source)
        XCTAssertEqual(draft.encodingHint, .utf8)
        let restored = EditorSession(recovered: .init(documentID: UUID(), generation: 1, text: draft.text,
            originPath: draft.originPath, encodingHint: draft.encodingHint, selection: draft.selection))
        defer { restored.detach() }
        XCTAssertNil(restored.documentURL)
        XCTAssertTrue(restored.requiresNewFile)
        XCTAssertEqual(restored.presentation?.kind, .json)
        XCTAssertEqual(restored.textView.string, source)
        let other = try DocumentFile.save("other", to: folder.appendingPathComponent("other.json"), encoding: .utf8)
        let overwrite = SaveRequest(url: other.url, encoding: .utf8, expectedSnapshot: other.diskSnapshot)
        for session in [imported, restored] {
            XCTAssertThrowsError(try DocumentOperations.save(overwrite, for: session, among: [session]))
        }
        XCTAssertEqual(try DocumentFile.read(other.url).text, "other")
        try FileManager.default.removeItem(at: input)
        let removed = SaveRequest(url: input, encoding: .utf8, expectedSnapshot: nil)
        for session in [imported, restored] {
            XCTAssertThrowsError(try DocumentOperations.save(removed, for: session, among: [session]))
            XCTAssertThrowsError(try DocumentOperations.prepareExport(removed, for: session, among: [session]))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: input.path))
    }

    @MainActor
    func testFormatHintOnlyAffectsTheUnsavedCopy() async throws {
        _ = NSApplication.shared
        let input = folder.appendingPathComponent("legacy.py")
        try Data("print(1)".utf8).write(to: input)
        let session = try FileOpeningDecision.importCopy(input, as: .gb18030).makeSession()
        defer { session.detach() }
        XCTAssertEqual(session.lineCommentPrefix, "#")
        let target = folder.appendingPathComponent("snippet.sql")
        let request = SaveRequest(url: target, encoding: .utf8, expectedSnapshot: nil)
        try DocumentOperations.save(request, for: session, among: [session])
        XCTAssertEqual(session.lineCommentPrefix, "--")
        XCTAssertNil(session.recoveryOriginPath)
        XCTAssertEqual(session.formatURL, target)
    }

    func testLongParagraphDoesNotTurnAnImportedPrefixIntoADocument() throws {
        let input = folder.appendingPathComponent("oversized")
        try Data(repeating: 0x61, count: TextLayoutBudget.editLimit + 1).write(to: input)
        XCTAssertThrowsError(try FileOpeningDecision.importCopy(input, as: .gb18030)) {
            XCTAssertTrue($0 is FileOpeningDecision.ImportError)
        }
        try Data(repeating: 0x61, count: TextLayoutBudget.wrapLimit + 1).write(to: input)
        guard case .imported(_, horizontal: true) = try FileOpeningDecision.importCopy(input, as: .gb18030)
        else { return XCTFail("The layout budget must apply to imported text") }
    }
}
