import Darwin
import Foundation
import XCTest
@testable import EditorCore

final class DocumentReadSafetyTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("FolivynReadSafety-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        directory = directory.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
        directory = nil
    }

    func testRegularFileReplacedByFIFOIsRejectedWithoutWaitingForWriter() throws {
        let target = try file("before FIFO")
        let completed = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            defer { completed.signal() }
            do {
                _ = try DocumentFile.read(target, beforeOpen: {
                    try FileManager.default.removeItem(at: target)
                    guard mkfifo(target.path, 0o600) == 0 else {
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                    }
                })
                XCTFail("A substituted FIFO must not become an editable document")
            } catch {
                XCTAssertEqual(error as? DocumentFileError, .notRegularFile(target))
            }
        }
        if completed.wait(timeout: .now() + 2) == .timedOut {
            XCTFail("Reading a substituted FIFO waited for a writer")
            // A regression must fail without leaving a blocked worker in the
            // test process. Opening/closing a writer releases a blocking open.
            let writer = Darwin.open(target.path, O_WRONLY | O_NONBLOCK | O_CLOEXEC)
            if writer >= 0 { _ = Darwin.close(writer) }
            XCTAssertEqual(completed.wait(timeout: .now() + 2), .success)
        }
    }

    func testRegularFileReplacedByDirectoryIsRejectedUsingOpenedDescriptor() throws {
        let target = try file("before directory")
        XCTAssertThrowsError(try DocumentFile.read(target, beforeOpen: {
            try FileManager.default.removeItem(at: target)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        })) { error in
            XCTAssertEqual(error as? DocumentFileError, .notRegularFile(target))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), [])
    }

    func testRegularFileReplacedByOversizedFileIsRejectedBeforeReading() throws {
        let target = try file("before large replacement")
        let replacement = try file("replacement")
        try resize(replacement, to: DocumentFile.maximumReadBytes + 1)
        XCTAssertThrowsError(try DocumentFile.read(target, beforeOpen: {
            XCTAssertEqual(Darwin.rename(replacement.path, target.path), 0)
        })) { error in
            XCTAssertEqual(error as? DocumentFileError,
                           .tooLarge(actualBytes: Int64(DocumentFile.maximumReadBytes + 1),
                                     limitBytes: DocumentFile.maximumReadBytes))
        }
    }

    func testRegularFileRemovedBeforeOpenReportsMissing() throws {
        let target = try file("before removal")
        XCTAssertThrowsError(try DocumentFile.read(target, beforeOpen: {
            try FileManager.default.removeItem(at: target)
        })) { error in
            XCTAssertEqual(error as? DocumentFileError, .fileNotFound(target))
        }
    }

    func testSymlinkSubstitutedAfterCanonicalizationIsNotFollowed() throws {
        let target = try file("before symlink")
        let other = try file("other document 中文 🦊")
        XCTAssertThrowsError(try DocumentFile.read(target, beforeOpen: {
            try FileManager.default.removeItem(at: target)
            try FileManager.default.createSymbolicLink(at: target, withDestinationURL: other)
        })) { error in
            guard case .readFailed(let failedURL, _) = error as? DocumentFileError else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(failedURL, target)
        }
        XCTAssertEqual(try Data(contentsOf: other), Data("other document 中文 🦊".utf8))
    }

    func testInitialUserSymlinkStillResolvesAndReadsExactBytes() throws {
        let source = "中文 🦊 e\u{301}\r\nsecond\rthird\n"
        let target = try file(source)
        let link = directory.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let loaded = try DocumentFile.read(link)
        XCTAssertEqual(loaded.url, target)
        XCTAssertEqual(Array(loaded.text.utf16), Array(source.utf16))
        XCTAssertEqual(loaded.diskSnapshot.byteCount, source.utf8.count)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), target.path)
    }

    func testStreamedSnapshotsMatchReadsAcrossChunksWithoutRequiringValidText() throws {
        let target = try file("")
        let mib = 1_024 * 1_024
        for count in [0, mib - 1, mib, mib + 1, DocumentFile.maximumReadBytes] {
            try Data(repeating: 0x61, count: count).write(to: target)
            let baseline = try DocumentFile.read(target).diskSnapshot
            XCTAssertEqual(try DocumentFile.snapshotIfPresent(target), baseline)
        }
        let baseline = try XCTUnwrap(DocumentFile.snapshotIfPresent(target))
        var bytes = try Data(contentsOf: target)
        bytes[bytes.count - 1] = 0xFF
        try bytes.write(to: target, options: .atomic)
        XCTAssertThrowsError(try DocumentFile.read(target))
        let binary = try XCTUnwrap(DocumentFile.snapshotIfPresent(target))
        XCTAssertNotEqual(binary, baseline)
        XCTAssertEqual(binary.byteCount, baseline.byteCount)
        try resize(target, to: bytes.count + 1)
        XCTAssertThrowsError(try DocumentFile.snapshotIfPresent(target))
        try FileManager.default.removeItem(at: target)
        XCTAssertNil(try DocumentFile.snapshotIfPresent(target))
    }

    func testCancelledSnapshotDoesNotReportAFileAsAbsent() async throws {
        let target = try file("bytes")
        let task = Task.detached {
            while !Task.isCancelled { await Task.yield() }
            return try DocumentFile.snapshotIfPresent(target)
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("A cancelled read cannot authorize a new destination")
        } catch is CancellationError { }
    }

    func testGrowthAfterDescriptorValidationStopsAtActualReadLimit() throws {
        let target = try file("small")
        XCTAssertThrowsError(try DocumentFile.read(target, beforeOpen: nil, afterValidation: {
            try self.resize(target, to: 100 * 1_024 * 1_024)
        })) { error in
            // The pre-read descriptor reported five bytes. The read loop sees
            // at most limit + 1, even though the file has since grown to 100 MiB.
            XCTAssertEqual(error as? DocumentFileError,
                           .tooLarge(actualBytes: Int64(DocumentFile.maximumReadBytes + 1),
                                     limitBytes: DocumentFile.maximumReadBytes))
        }
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.intValue,
                       100 * 1_024 * 1_024)
    }

    func testReadContinuesOnValidatedDescriptorAfterPathReplacement() throws {
        let original = "original 中文 🦊\r\n"
        let target = try file(original)
        let replacement = Data("replacement on disk".utf8)
        let loaded = try DocumentFile.read(target, beforeOpen: nil, afterValidation: {
            try replacement.write(to: target, options: .atomic)
        })
        XCTAssertEqual(Array(loaded.text.utf16), Array(original.utf16))
        XCTAssertEqual(loaded.diskSnapshot.byteCount, original.utf8.count)
        XCTAssertEqual(try Data(contentsOf: target), replacement)
        XCTAssertNotEqual(try DocumentFile.read(target).diskSnapshot, loaded.diskSnapshot)
    }

    func testExactlyMaximumBytesRemainsReadable() throws {
        let target = try file("")
        try Data(repeating: 0x61, count: DocumentFile.maximumReadBytes).write(to: target)
        let loaded = try DocumentFile.read(target)
        XCTAssertEqual(loaded.diskSnapshot.byteCount, DocumentFile.maximumReadBytes)
        XCTAssertEqual(loaded.text.utf8.count, DocumentFile.maximumReadBytes)
    }

    private func file(_ text: String) throws -> URL {
        let url = directory.appendingPathComponent(UUID().uuidString)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func resize(_ url: URL, to byteCount: Int) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(byteCount))
    }
}
