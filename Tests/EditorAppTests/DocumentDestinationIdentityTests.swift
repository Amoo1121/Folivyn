import AppKit
import EditorCore
import XCTest
@testable import EditorApp

final class DocumentDestinationIdentityTests: XCTestCase {
    @MainActor
    func testCaseOnlyRenameCannotTurnAnOpenDocumentIntoAnOverwriteDestination() async throws {
        _ = NSApplication.shared
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: folder) }
        let original = try DocumentFile.save("original", to: folder.appendingPathComponent("Source.txt"), encoding: .utf8)
        let renamed = folder.appendingPathComponent("source.txt")
        let owner = EditorSession(file: original)
        let other = EditorSession()
        defer { owner.detach(); other.detach() }
        let sessions = [owner, other]
        owner.textView.insertText("local ", replacementRange: NSRange(location: 0, length: 0))
        other.textView.insertText("another tab", replacementRange: NSRange(location: 0, length: 0))

        try manager.moveItem(at: original.url, to: renamed)
        try Data("external".utf8).write(to: renamed, options: .atomic)
        let chosen = try SaveDestinationChoice(capturing: renamed)
        let request = SaveRequest(url: chosen.url, encoding: .utf8, expectedSnapshot: chosen.expectedSnapshot)
        guard manager.fileExists(atPath: original.url.path) else {
            // On a case-sensitive volume the old name and new name are independent.
            let validated = try DocumentOperations.validate(request, for: other, among: sessions, copy: false)
            XCTAssertEqual(validated.url, chosen.url)
            return
        }

        let alias = folder.appendingPathComponent("link.txt")
        try manager.createSymbolicLink(at: alias, withDestinationURL: renamed)
        XCTAssertTrue(try DocumentOperations.owner(of: LocalDocumentURL.resolve(alias), among: sessions) === owner)
        XCTAssertThrowsError(try DocumentOperations.save(request, for: other, among: sessions)) {
            XCTAssertEqual($0 as? DocumentOperationError, .openDestination(owner.name))
        }
        XCTAssertThrowsError(try DocumentOperations.save(request, for: owner, among: sessions, copy: true)) {
            XCTAssertEqual($0 as? DocumentOperationError, .originalDestination)
        }
        XCTAssertThrowsError(try DocumentOperations.save(request, for: owner, among: sessions)) {
            XCTAssertEqual($0 as? DocumentFileError, .externalConflict(original.url))
        }
        XCTAssertEqual(try DocumentFile.read(renamed).text, "external")
        XCTAssertEqual(owner.file?.diskSnapshot, original.diskSnapshot)
        XCTAssertTrue(owner.diskChanged)
        XCTAssertTrue(owner.dirty)
        XCTAssertTrue(other.dirty)
        XCTAssertNil(other.documentURL)
    }

    @MainActor
    func testMissingOriginalNameStaysReservedForOpenTabsAndDrafts() async throws {
        _ = NSApplication.shared
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: folder) }
        let file = try DocumentFile.save("original", to: folder.appendingPathComponent("Old.txt"), encoding: .utf8)
        let alternate = try LocalDocumentURL.destination(folder.appendingPathComponent("old.txt"), followingFinalLink: false)
        let sameName = manager.fileExists(atPath: alternate.path)
        try manager.removeItem(at: file.url)
        let draft = DraftRecoverySnapshot(documentID: UUID(), generation: 1, text: "draft", originPath: file.url.path)
        let restored = EditorSession(recovered: draft)
        let owner = EditorSession(file: file)
        defer { restored.detach(); owner.detach() }
        let request = SaveRequest(url: alternate, encoding: .utf8, expectedSnapshot: nil)
        XCTAssertEqual(DocumentOperations.owner(of: alternate, among: [owner]) === owner, sameName)
        guard sameName else {
            XCTAssertNoThrow(try DocumentOperations.prepareExport(draft, to: alternate, among: [owner]))
            return
        }
        XCTAssertThrowsError(try DocumentOperations.prepareExport(draft, to: alternate, among: [])) {
            XCTAssertEqual($0 as? DocumentOperationError, .originalDestination)
        }
        XCTAssertThrowsError(try DocumentOperations.save(request, for: restored, among: [restored])) {
            XCTAssertEqual($0 as? DocumentOperationError, .originalDestination)
        }
        XCTAssertFalse(manager.fileExists(atPath: alternate.path))
    }
}
