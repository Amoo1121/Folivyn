import Foundation
import XCTest
@testable import EditorCore

final class LocalDocumentURLTests: XCTestCase {
    func testAllFileOperationsRefuseAmbiguousNamesBeforeStandardization() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let base = folder.absoluteString
        let original = folder.appendingPathComponent("file.txt")
        try Data("original".utf8).write(to: original)
        let candidates = [
            "file://remote.invalid" + folder.path + "/file.txt",
            "file://user@localhost" + folder.path + "/file.txt",
            base + "file.txt?part=1", base + "file.txt#name",
            base + "a%2Fb", base + "a%2fb", base + "a%00b"
        ]
        for value in candidates {
            let url = try XCTUnwrap(URL(string: value))
            let check: (Error) -> Void = { XCTAssertEqual($0 as? DocumentFileError, .invalidURL(url)) }
            XCTAssertThrowsError(try DocumentFile.read(url), value, check)
            XCTAssertThrowsError(try TextPreview.read(url), value, check)
            XCTAssertThrowsError(try DocumentFile.snapshotIfPresent(url), value, check)
            XCTAssertThrowsError(try DocumentFile.save("text", to: url, encoding: .utf8), value, check)
            XCTAssertThrowsError(try DocumentFile.exportCopy("copy", to: url, encoding: .utf8), value, check)
        }
        XCTAssertEqual(try Data(contentsOf: original), Data("original".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["file.txt"])
    }

    func testMissingDirectoryURLCannotBePublishedAsARegularFile() throws {
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        XCTAssertThrowsError(try DocumentFile.save("test", to: target, encoding: .utf8))
        XCTAssertThrowsError(try DocumentFile.exportCopy("test", to: target, encoding: .utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    func testEscapedLiteralNamesAndLocalhostStillRoundTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let local = folder.appendingPathComponent("中文 🦊 ?# %2F %00.txt")
        let explicit = try XCTUnwrap(URL(string: "file://localhost" + local.path(percentEncoded: true)))
        let written = try DocumentFile.save("text", to: explicit, encoding: .utf8)
        XCTAssertEqual(written.url, local.standardizedFileURL.resolvingSymlinksInPath())
        XCTAssertEqual(try DocumentFile.read(local).text, "text")
        XCTAssertEqual(try TextPreview.read(explicit).text, "text")
    }
}
