import Darwin
import EditorCore
import XCTest
@testable import EditorApp

final class DraftRecoveryCapacityTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        let path = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(path) }
        root = URL(fileURLWithPath: String(cString: path), isDirectory: true)
            .appendingPathComponent("FolivynCapacity-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private let limit = DraftRecoveryLimits(maximumDraftCount: 1)

    private func interrupted(_ snapshot: DraftRecoverySnapshot) async throws -> DraftRecoveryStore {
        let writer = try DraftRecoveryStore(directory: root, limits: limit)
        try await writer.save(snapshot)
        await writer.close()
        return try DraftRecoveryStore(directory: root, limits: limit)
    }

    @MainActor
    func testLastAvailableDraftCanBeRestoredEditedAndRecoveredAgain() async throws {
        let saved = DraftRecoverySnapshot(documentID: UUID(), generation: 9, text: "e\u{301} 中文 🦊\r\n",
            originPath: "/never/open/source.txt", encodingHint: .utf16BigEndianBOM,
            selection: .init(location: 0, length: 2))
        let store = try await interrupted(saved)
        let coordinator = DraftRecoveryCoordinator(store: store, snapshotProvider: { _ in .init(text: "new text") })
        let scan = try await coordinator.scan()
        let draft = try XCTUnwrap(scan.drafts.first)
        let claim = try await coordinator.claim(draft, as: UUID(), canReuseID: true)
        XCTAssertNil(claim.cleanupIssue)
        XCTAssertEqual(claim.snapshot, saved)
        let afterClaim = try await coordinator.scan()
        XCTAssertTrue(afterClaim.drafts.isEmpty)
        XCTAssertTrue(coordinator.schedule(documentID: claim.snapshot.documentID))
        guard case .completed = await coordinator.finish() else { return XCTFail("Failed to update restored draft") }
        let next = try DraftRecoveryStore(directory: root, limits: limit)
        let recovered = try await next.scan()
        XCTAssertEqual(recovered.drafts.map(\.snapshot.text), ["new text"])
        XCTAssertEqual(recovered.drafts.map(\.snapshot.generation), [10])
        await next.close()
    }

    @MainActor
    func testByteLimitTransferPreservesTheOriginalFileThroughAnotherRestart() async throws {
        let limits = DraftRecoveryLimits(maximumSnapshotBytes: 2_048, maximumTotalBytes: 2_048)
        let writer = try DraftRecoveryStore(directory: root, limits: limits)
        let saved = DraftRecoverySnapshot(documentID: UUID(), generation: 7, text: String(repeating: "x", count: 1_200))
        try await writer.save(saved)
        await writer.close()
        let store = try DraftRecoveryStore(directory: root, limits: limits)
        let coordinator = DraftRecoveryCoordinator(store: store, snapshotProvider: { _ in nil })
        let scan = try await coordinator.scan()
        let draft = try XCTUnwrap(scan.drafts.first)
        let source = root.appendingPathComponent(writer.instanceID.uuidString)
            .appendingPathComponent(saved.documentID.uuidString + ".draft")
        let inode = try FileManager.default.attributesOfItem(atPath: source.path)[.systemFileNumber] as? NSNumber
        let claim = try await coordinator.claim(draft, as: UUID(), canReuseID: true)
        XCTAssertEqual(claim.snapshot, saved)
        let destination = root.appendingPathComponent(store.instanceID.uuidString)
            .appendingPathComponent(source.lastPathComponent)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: destination.path)[.systemFileNumber] as? NSNumber,
                       try XCTUnwrap(inode))
        guard case .completed = await coordinator.finish() else { return XCTFail("Unexpected close failure") }
        let next = try DraftRecoveryStore(directory: root, limits: limits)
        let recovered = try await next.scan()
        XCTAssertEqual(recovered.drafts.map(\.snapshot), [saved])
        await next.close()
    }

    @MainActor
    func testOpenOrPreviouslyClearedIDCannotClaimAnUntrustedSnapshot() async throws {
        let saved = DraftRecoverySnapshot(documentID: UUID(), generation: 9, text: "unrelated")
        let store = try await interrupted(saved)
        let coordinator = DraftRecoveryCoordinator(store: store, snapshotProvider: { _ in nil })
        let scan = try await coordinator.scan()
        let draft = try XCTUnwrap(scan.drafts.first)
        for canReuse in [false, true] {
            if canReuse { XCTAssertTrue(coordinator.clear(documentID: saved.documentID)) }
            do {
                _ = try await coordinator.claim(draft, as: UUID(), canReuseID: canReuse)
                XCTFail("An existing document's ID must remain reserved")
            } catch { XCTAssertEqual(error as? DraftRecoveryError, .draftCountLimit) }
            let after = try await coordinator.scan()
            XCTAssertEqual(after.drafts.map(\.snapshot), [saved])
        }
        guard case .completed = await coordinator.finish() else { return XCTFail("Unexpected close failure") }
    }

    @MainActor
    func testChangedDraftCannotBeTransferredUsingAnOldReference() async throws {
        let saved = DraftRecoverySnapshot(documentID: UUID(), generation: 9, text: "expected")
        let store = try await interrupted(saved)
        let coordinator = DraftRecoveryCoordinator(store: store, snapshotProvider: { _ in nil })
        let scan = try await coordinator.scan()
        let draft = try XCTUnwrap(scan.drafts.first)
        let second = try DraftRecoveryStore(directory: root)
        let newer = DraftRecoverySnapshot(documentID: saved.documentID, generation: 10, text: "changed on disk")
        try await second.save(newer)
        await second.close()
        let name = saved.documentID.uuidString + ".draft"
        let oldPath = root.appendingPathComponent(draft.reference.instanceID.uuidString).appendingPathComponent(name)
        let newPath = root.appendingPathComponent(second.instanceID.uuidString).appendingPathComponent(name)
        XCTAssertEqual(rename(newPath.path, oldPath.path), 0)
        do {
            _ = try await coordinator.claim(draft, as: UUID(), canReuseID: true)
            XCTFail("Old reference accepted")
        } catch { XCTAssertEqual(error as? DraftRecoveryError, .changedRecovery) }
        let after = try await coordinator.scan()
        XCTAssertEqual(after.drafts.map(\.snapshot), [newer])
        let current = try XCTUnwrap(after.drafts.first)
        let restored = try await coordinator.claim(current, as: UUID(), canReuseID: true)
        XCTAssertEqual(restored.snapshot, newer)
        XCTAssertTrue(coordinator.clear(documentID: restored.snapshot.documentID))
        guard case .completed = await coordinator.finish() else { return XCTFail("Unable to clear restored draft") }
        let next = try DraftRecoveryStore(directory: root, limits: limit)
        let remaining = try await next.scan()
        XCTAssertTrue(remaining.drafts.isEmpty)
        await next.close()
    }
}
