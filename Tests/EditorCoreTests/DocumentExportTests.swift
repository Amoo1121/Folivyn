import Foundation
import XCTest
@testable import EditorCore

final class DocumentExportTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        directory = directory.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    func testExportPreservesEveryByteAcrossChunkBoundaries() throws {
        let unit = "🦊e\u{301}\r\n中文\n\r\u{FEFF}"
        for text in ["", String(repeating: "a", count: 65_535) + String(repeating: unit, count: 10_000)] {
            for (encoding, mark, codec) in [
                (TextFileEncoding.utf8, Data(), String.Encoding.utf8),
                (.utf8BOM, Data([0xEF, 0xBB, 0xBF]), .utf8),
                (.utf16LittleEndianBOM, Data([0xFF, 0xFE]), .utf16LittleEndian),
                (.utf16BigEndianBOM, Data([0xFE, 0xFF]), .utf16BigEndian)
            ] {
                let url = directory.appendingPathComponent(UUID().uuidString)
                let expected = mark + (try XCTUnwrap(text.data(using: codec)))
                try DocumentFile.exportCopy(text, to: url, encoding: encoding)
                XCTAssertEqual(try Data(contentsOf: url), expected)
                XCTAssertEqual(encoding.byteCount(for: text), expected.count)
            }
        }
    }

    func testOversizedEditExportsWholeBufferWithoutChangingOriginalOrItsSnapshot() throws {
        let original = try DocumentFile.save("original", to: directory.appendingPathComponent("source"), encoding: .utf8)
        let text = String(repeating: "x", count: DocumentFile.maximumReadBytes) + "🦊\r\n"
        let copy = directory.appendingPathComponent("export.txt")
        XCTAssertThrowsError(try DocumentFile.save(text, to: original.url, encoding: .utf8,
                                                    expectedSnapshot: original.diskSnapshot))
        try DocumentFile.exportCopy(text, to: copy, encoding: .utf8)
        XCTAssertEqual(try Data(contentsOf: copy), Data(text.utf8))
        XCTAssertEqual(try DocumentFile.read(original.url).diskSnapshot, original.diskSnapshot)
        XCTAssertThrowsError(try DocumentFile.read(copy)) { error in
            guard case .tooLarge = error as? DocumentFileError else { return XCTFail("Unexpected error \(error)") }
        }
    }

    func testExportRequiresANewNameAndNeverFollowsFinalLinks() throws {
        let original = directory.appendingPathComponent("original")
        let data = Data("do not replace".utf8)
        try data.write(to: original)
        let missing = directory.appendingPathComponent("absent")
        let link = directory.appendingPathComponent("link")
        let dangling = directory.appendingPathComponent("dangling")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: original)
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: missing)
        for occupied in [original, link, dangling] {
            XCTAssertThrowsError(try DocumentFile.exportCopy("new", to: occupied, encoding: .utf8)) { error in
                XCTAssertEqual(error as? DocumentFileError, .externalConflict(occupied))
            }
        }
        XCTAssertEqual(try Data(contentsOf: original), data)
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
        XCTAssertThrowsError(try DocumentFile.exportCopy("text", to: XCTUnwrap(URL(string: "https://example.invalid/")), encoding: .utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(),
                       ["dangling", "link", "original"])
    }

    func testCancellationCleansTemporaryAndDoesNotPublishPartialCopy() async throws {
        let target = directory.appendingPathComponent("copy.txt")
        let result = await Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            try DocumentFile.exportCopy(String(repeating: "中", count: 100_000), to: target, encoding: .utf8BOM)
        }.result
        guard case .failure(is CancellationError) = result else { return XCTFail("Expected cancellation") }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }
}
