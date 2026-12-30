#if FOLIVYN_VOLUME_CHECKS
import AppKit
import EditorCore
import XCTest
@testable import EditorApp

/// Runs only on the private disk image created by scripts/verify-volumes.sh.
final class VolumeChecks: XCTestCase {
    private let contents = "原稿 🐈\r\n"

    private func volume(readOnly: Bool) throws -> URL {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["FOLIVYN_TEST_VOLUME"])
        let url = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
        let values = try url.resourceValues(forKeys: [.volumeNameKey, .volumeIsReadOnlyKey,
            .volumeSupportsCaseSensitiveNamesKey, .volumeTotalCapacityKey, .volumeURLKey])
        guard values.volumeName == "FolivynChecks", values.volumeIsReadOnly == readOnly,
              values.volumeSupportsCaseSensitiveNames == true, (values.allValues[.volumeURLKey] as? URL)?.path == url.path,
              let capacity = values.volumeTotalCapacity, (1...134_217_728).contains(capacity) else {
            throw POSIXError(.EINVAL)
        }
        return url
    }

    @MainActor
    func testDistinctNames() async throws {
        _ = NSApplication.shared
        let root = try volume(readOnly: false)
        let upper = try DocumentFile.save(contents, to: root.appendingPathComponent("Example.txt"),
                                          encoding: .utf16BigEndianBOM)
        let lower = try DocumentFile.save("other", to: root.appendingPathComponent("example.txt"), encoding: .utf8)
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: upper.url)
        XCTAssertEqual(try FileDropURLs.validate([upper.url, lower.url, alias]), [upper.url, lower.url])
        let a = EditorSession(file: upper), b = EditorSession(file: lower)
        defer { a.detach(); b.detach() }
        XCTAssertTrue(DocumentOperations.owner(of: lower.url, among: [a, b]) === b)
        XCTAssertTrue(try DocumentOperations.owner(of: LocalDocumentURL.resolve(alias), among: [b, a]) === a)
        b.textView.insertText("changed ", replacementRange: NSRange(location: 0, length: 0))
        let request = SaveRequest(url: lower.url, encoding: lower.encoding, expectedSnapshot: lower.diskSnapshot)
        try DocumentOperations.save(request, for: b, among: [a, b])
        XCTAssertEqual(try DocumentFile.read(lower.url).text, "changed other")
        XCTAssertEqual(try DocumentFile.read(alias).diskSnapshot, upper.diskSnapshot)
        XCTAssertThrowsError(try DocumentOperations.save(request, for: a, among: [a, b])) {
            XCTAssertEqual($0 as? DocumentOperationError, .openDestination("example.txt"))
        }
    }

    @MainActor
    func testFailurePreservesEditorAndBytes() async throws {
        _ = NSApplication.shared
        let full = ProcessInfo.processInfo.environment["FOLIVYN_TEST_FULL"] == "1"
        let root = try volume(readOnly: !full)
        let original = try DocumentFile.read(root.appendingPathComponent("Example.txt"))
        XCTAssertEqual(original.text, contents)
        XCTAssertEqual(original.encoding, .utf16BigEndianBOM)
        let session = EditorSession(file: original)
        defer { session.detach() }
        let change = full ? String(repeating: String(repeating: "x", count: 63) + "\n", count: 65_536) : "local "
        session.undoStack.beginUndoGrouping()
        session.textView.insertText(change, replacementRange: NSRange(location: 0, length: 0))
        session.undoStack.endUndoGrouping()
        let request = SaveRequest(url: original.url, encoding: original.encoding, expectedSnapshot: original.diskSnapshot)
        let output = root.appendingPathComponent("export.txt")
        if full {
            let filler = root.appendingPathComponent("occupancy")
            let size = try filler.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let size, size > 96 * 1_024 * 1_024 else { throw POSIXError(.EINVAL) }
            // Leave room for metadata and a small original, but not a staged 8 MiB replacement.
            XCTAssertThrowsError(try DocumentFile.exportCopy(change, to: output, encoding: original.encoding))
        }
        XCTAssertThrowsError(try DocumentOperations.save(request, for: session, among: [session])) {
            guard case DocumentFileError.saveFailed = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertThrowsError(try DocumentFile.save(change, to: output, encoding: original.encoding))
        XCTAssertTrue(session.dirty)
        XCTAssertTrue(session.undoStack.canUndo)
        XCTAssertEqual(session.textView.string, change + contents)
        XCTAssertEqual(session.file?.diskSnapshot, original.diskSnapshot)
        XCTAssertEqual(try DocumentFile.read(original.url).diskSnapshot, original.diskSnapshot)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertFalse(names.contains { $0.hasPrefix(".folivyn-") })
        if full {
            try FileManager.default.removeItem(at: root.appendingPathComponent("occupancy"))
            try DocumentOperations.save(request, for: session, among: [session])
            XCTAssertEqual(try DocumentFile.read(original.url).text, change + contents)
            XCTAssertFalse(session.dirty)
            session.undoStack.undo()
            XCTAssertEqual(session.textView.string, contents)
            XCTAssertTrue(session.dirty)
        }
    }
}
#endif
