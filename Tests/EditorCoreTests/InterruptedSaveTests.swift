import Darwin
import Foundation
import XCTest
@testable import EditorCore

/// Run the real writer in a disposable process. An immediate exit skips
/// Swift defers, including the writer's normal cleanup of its staged file.
final class InterruptedSaveTests: XCTestCase {
    private enum Stop: Int32, CaseIterable {
        case beforeCreate = 41, beforeReplace, afterReplace
    }

    private let original = "before\r\n"
    private let replacement = "updated 🦊 e\u{301}\r\n"
    private let draft = "updated 🦊 e\u{301}\r\nlater unsaved edit\n"

    func testProcessExitAroundPublicationPreservesCompleteFileAndLastDraft() async throws {
        let environment = ProcessInfo.processInfo.environment
        let manager = FileManager.default
        // The recovery store refuses the /var alias even in test fixtures.
        let canonical = try XCTUnwrap(realpath(manager.temporaryDirectory.path, nil))
        defer { free(canonical) }
        let root = URL(fileURLWithPath: String(cString: canonical), isDirectory: true)
        if let raw = environment["FOLIVYN_TEST_SAVE_EXIT"] {
            // The test helper accepts a UUID, never an arbitrary destination.
            let stop = try XCTUnwrap(Int32(raw).flatMap(Stop.init(rawValue:)))
            let id = try XCTUnwrap(environment["FOLIVYN_TEST_SAVE_ID"].flatMap(UUID.init(uuidString:)))
            let folder = root.appendingPathComponent("FolivynExit-\(id)")
            try manager.createDirectory(at: folder, withIntermediateDirectories: false,
                                        attributes: [.posixPermissions: 0o700])
            let url = folder.appendingPathComponent("test.txt")
            let file = stop == .beforeCreate ? nil : try DocumentFile.save(original, to: url, encoding: .utf8BOM)
            let store = try DraftRecoveryStore(directory: folder.appendingPathComponent("Recovery"))
            try await store.save(.init(documentID: id, generation: 3, text: draft,
                                       originPath: file?.url.path, encodingHint: .utf8BOM))
            try withExtendedLifetime(store) {
                _ = try DocumentFile.save(replacement, to: url, encoding: .utf8BOM,
                    expectedSnapshot: file?.diskSnapshot,
                    beforeNewFilePublish: { _exit(Stop.beforeCreate.rawValue) },
                    beforeReplacement: { if stop == .beforeReplace { _exit(Stop.beforeReplace.rawValue) } })
                _exit(Stop.afterReplace.rawValue)
            }
        }

        for stop in Stop.allCases {
            let id = UUID()
            let folder = root.appendingPathComponent("FolivynExit-\(id)")
            let url = folder.appendingPathComponent("test.txt")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            process.arguments = ["xctest", "-XCTest",
                "EditorCoreTests.InterruptedSaveTests/testProcessExitAroundPublicationPreservesCompleteFileAndLastDraft",
                Bundle(for: Self.self).bundlePath]
            var settings = environment
            settings["FOLIVYN_TEST_SAVE_EXIT"] = String(stop.rawValue)
            settings["FOLIVYN_TEST_SAVE_ID"] = id.uuidString
            process.environment = settings
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            let finished = expectation(description: "Save subprocess ended at \(stop)")
            process.terminationHandler = { _ in finished.fulfill() }
            try process.run()
            defer {
                if process.isRunning { process.terminate() }
                try? manager.removeItem(at: folder)
            }
            await fulfillment(of: [finished], timeout: 8)
            guard !process.isRunning else { return XCTFail("Save helper timed out") }
            XCTAssertEqual(process.terminationReason, .exit)
            guard process.terminationStatus == stop.rawValue else {
                return XCTFail("Helper exited with \(process.terminationStatus) before reaching \(stop)")
            }
            let bom = Data([0xEF, 0xBB, 0xBF])
            if stop == .beforeCreate {
                XCTAssertFalse(manager.fileExists(atPath: url.path))
            } else {
                let expected = stop == .beforeReplace ? original : replacement
                XCTAssertEqual(try Data(contentsOf: url), bom + Data(expected.utf8))
            }
            let staged = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix(".folivyn-") && $0.pathExtension == "tmp" }
            if stop == .afterReplace {
                XCTAssertTrue(staged.isEmpty)
            } else {
                XCTAssertEqual(staged.count, 1)
                XCTAssertEqual(try Data(contentsOf: XCTUnwrap(staged.first)), bom + Data(replacement.utf8))
            }
            let store = try DraftRecoveryStore(directory: folder.appendingPathComponent("Recovery"))
            let scan = try await store.scan()
            await store.close()
            XCTAssertEqual(scan.activeInstanceCount, 0)
            XCTAssertTrue(scan.issues.isEmpty)
            XCTAssertEqual(scan.drafts.count, 1)
            let snapshot = try XCTUnwrap(scan.drafts.first?.snapshot)
            XCTAssertEqual(snapshot.documentID, id)
            XCTAssertEqual(snapshot.generation, 3)
            let expectedOrigin = stop == .beforeCreate ? nil : try LocalDocumentURL.destination(url).path
            XCTAssertEqual(snapshot.originPath, expectedOrigin)
            XCTAssertEqual(snapshot.encodingHint, .utf8BOM)
            XCTAssertEqual(Data(snapshot.text.utf8), Data(draft.utf8))
        }
    }
}
