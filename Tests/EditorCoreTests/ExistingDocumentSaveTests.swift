import Darwin
import Foundation
import XCTest
@testable import EditorCore

final class ExistingDocumentSaveTests: XCTestCase {
    private var folder: URL!
    private var target: URL { folder.appendingPathComponent("source.py") }
    private let attribute = "io.github.amoo1121.Folivyn.fixture"

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        folder = folder.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func attributes(_ url: URL) throws -> stat {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw POSIXError(.EIO) }
        return info
    }

    private func aclDescription(_ url: URL) throws -> String {
        let acl = try XCTUnwrap(acl_get_file(url.path, ACL_TYPE_EXTENDED))
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        let description = try XCTUnwrap(acl_to_text(acl, nil))
        defer { acl_free(description) }
        return String(cString: description)
    }

    private func expectAttribute(_ name: String, bytes: Data) {
        var result = Data(count: bytes.count)
        let count = result.withUnsafeMutableBytes {
            getxattr(target.path, name, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
        }
        XCTAssertEqual(count, bytes.count, name)
        XCTAssertEqual(result, bytes, name)
    }

    func testSavePreservesLocalMetadataAndRefreshesModificationTime() throws {
        let original = try DocumentFile.save("old", to: target, encoding: .utf8)
        let tagKey = "com.apple.metadata:_kMDItemUserTags"
        let tags = try PropertyListSerialization.data(fromPropertyList: ["Folivyn test\n0"],
                                                       format: .binary, options: 0)
        let custom = Data([0x00, 0xFF, 0x01, 0x02])
        for (name, bytes) in [(tagKey, tags), (attribute, custom)] {
            let result = bytes.withUnsafeBytes {
                setxattr(target.path, name, $0.baseAddress, $0.count, 0, XATTR_CREATE)
            }
            try XCTSkipIf(result != 0 && errno == ENOTSUP, "Volume lacks extended attributes")
            XCTAssertEqual(result, 0)
        }
        let acl = try XCTUnwrap(acl_from_text(
            "!#acl 1\ngroup:ABCDEFAB-CDEF-ABCD-EFAB-CDEF0000000C:everyone:12:deny:delete_child\n"))
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        let installed = acl_set_file(target.path, ACL_TYPE_EXTENDED, acl)
        try XCTSkipIf(installed != 0 && errno == ENOTSUP, "Volume lacks ACLs")
        XCTAssertEqual(installed, 0)
        XCTAssertEqual(chmod(target.path, 0o750), 0)
        XCTAssertEqual(chflags(target.path, UInt32(UF_NODUMP)), 0)
        let previous = Date(timeIntervalSince1970: 1_580_000_000)
        try FileManager.default.setAttributes([.creationDate: previous, .modificationDate: previous], ofItemAtPath: target.path)
        let before = try attributes(target)
        let permissions = try aclDescription(target)

        let saved = try DocumentFile.save("new contents 🦊\n", to: target, encoding: .utf8,
                                          expectedSnapshot: original.diskSnapshot)
        XCTAssertEqual(try DocumentFile.read(target).diskSnapshot, saved.diskSnapshot)
        let after = try attributes(target)
        XCTAssertNotEqual(before.st_ino, after.st_ino)
        XCTAssertEqual(after.st_mode, before.st_mode)
        XCTAssertEqual(after.st_uid, before.st_uid)
        XCTAssertEqual(after.st_gid, before.st_gid)
        XCTAssertEqual(after.st_flags, before.st_flags)
        XCTAssertEqual(after.st_birthtimespec.tv_sec, before.st_birthtimespec.tv_sec)
        XCTAssertGreaterThan(after.st_mtimespec.tv_sec, before.st_mtimespec.tv_sec)
        expectAttribute(tagKey, bytes: tags)
        expectAttribute(attribute, bytes: custom)
        XCTAssertEqual(try aclDescription(target), permissions)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["source.py"])
    }

    func testReadOnlyFileInWritableDirectoryCannotBeSilentlyReplaced() throws {
        try XCTSkipIf(geteuid() == 0, "Run the permission check as an ordinary user")
        let file = try DocumentFile.save("keep me", to: target, encoding: .utf8)
        XCTAssertEqual(chmod(target.path, 0o400), 0)
        defer { _ = chmod(target.path, 0o600) }
        let before = try attributes(target)
        XCTAssertThrowsError(try DocumentFile.save("change", to: target, encoding: .utf8,
                                                   expectedSnapshot: file.diskSnapshot))
        XCTAssertEqual(try attributes(target).st_ino, before.st_ino)
        XCTAssertEqual(try Data(contentsOf: target), Data("keep me".utf8))
    }

    func testCancelledPublicationKeepsExactOriginalAndRemovesTemporary() throws {
        let file = try DocumentFile.save("initial", to: target, encoding: .utf8)
        XCTAssertThrowsError(try DocumentFile.save("pending", to: target, encoding: .utf8,
            expectedSnapshot: file.diskSnapshot, beforeNewFilePublish: nil,
            beforeReplacement: { throw CancellationError() }, requireConfirmedPath: true)) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertEqual(try Data(contentsOf: target), Data("initial".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [target.lastPathComponent])
    }

    func testFailureAfterSyncLeavesTheOriginalAndRemovesTheStagedCopy() throws {
        let original = try DocumentFile.save("original", to: target, encoding: .utf8)
        let identity = try attributes(target)
        XCTAssertThrowsError(try DocumentFile.save("replacement", to: target, encoding: .utf8,
            expectedSnapshot: original.diskSnapshot, beforeNewFilePublish: nil, beforeReplacement: {
                let names = try FileManager.default.contentsOfDirectory(atPath: self.folder.path)
                XCTAssertTrue(names.contains(where: { $0.hasPrefix(".folivyn-") }))
                XCTAssertEqual(try Data(contentsOf: self.target), Data("original".utf8))
                throw POSIXError(.ENOSPC)
            })) {
            guard case .saveFailed = $0 as? DocumentFileError else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(try attributes(target).st_ino, identity.st_ino)
        XCTAssertEqual(try Data(contentsOf: target), Data("original".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["source.py"])
    }

    func testLastCheckRejectsLateContentMetadataLinkAndIdentityChanges() throws {
        enum Change: CaseIterable { case write, replace, chmod, link, symlink, remove }
        for change in Change.allCases {
            let manager = FileManager.default
            let sibling = folder.appendingPathComponent("other")
            let file = try DocumentFile.save("first", to: target, encoding: .utf8)
            XCTAssertThrowsError(try DocumentFile.save("mine", to: target, encoding: .utf8,
                expectedSnapshot: file.diskSnapshot, beforeNewFilePublish: nil, beforeReplacement: {
                    switch change {
                    case .write: try Data("other".utf8).write(to: self.target)
                    case .replace: try Data("other".utf8).write(to: self.target, options: .atomic)
                    case .chmod: XCTAssertEqual(chmod(self.target.path, 0o400), 0)
                    case .link: try manager.linkItem(at: self.target, to: sibling)
                    case .symlink:
                        try Data("link!".utf8).write(to: sibling)
                        try manager.removeItem(at: self.target)
                        try manager.createSymbolicLink(at: self.target, withDestinationURL: sibling)
                    case .remove: try manager.removeItem(at: self.target)
                    }
                })) {
                XCTAssertEqual($0 as? DocumentFileError, .externalConflict(self.target), "\(change)")
            }
            switch change {
            case .write, .replace: XCTAssertEqual(try Data(contentsOf: target), Data("other".utf8))
            case .chmod, .link: XCTAssertEqual(try Data(contentsOf: target), Data("first".utf8))
            case .symlink:
                XCTAssertEqual(try manager.destinationOfSymbolicLink(atPath: target.path), sibling.path)
                XCTAssertEqual(try Data(contentsOf: sibling), Data("link!".utf8))
            case .remove: XCTAssertFalse(manager.fileExists(atPath: target.path))
            }
            let names = try manager.contentsOfDirectory(atPath: folder.path)
            XCTAssertFalse(names.contains(where: { $0.hasPrefix(".folivyn-") }))
            if manager.fileExists(atPath: target.path) { try manager.removeItem(at: target) }
            if manager.fileExists(atPath: sibling.path) { try manager.removeItem(at: sibling) }
        }
    }

    func testSavingUnchangedBytesPreservesIdentityAndNeverRequiresWritePermission() throws {
        let file = try DocumentFile.save("same", to: target, encoding: .utf8)
        XCTAssertEqual(chmod(target.path, 0o400), 0)
        defer { _ = chmod(target.path, 0o600) }
        let before = try attributes(target)
        let result = try DocumentFile.save("same", to: target, encoding: .utf8,
                                            expectedSnapshot: file.diskSnapshot)
        XCTAssertEqual(result.diskSnapshot, file.diskSnapshot)
        let after = try attributes(target)
        XCTAssertEqual(before.st_ino, after.st_ino)
        XCTAssertEqual(before.st_mtimespec.tv_sec, after.st_mtimespec.tv_sec)
        XCTAssertEqual(before.st_mtimespec.tv_nsec, after.st_mtimespec.tv_nsec)
    }

    func testParentRenamedDuringSaveDoesNotPublishIntoEitherDirectory() throws {
        let parent = folder.appendingPathComponent("original")
        let moved = folder.appendingPathComponent("moved")
        let url = parent.appendingPathComponent("file")
        let manager = FileManager.default
        try manager.createDirectory(at: parent, withIntermediateDirectories: false)
        let file = try DocumentFile.save("source", to: url, encoding: .utf8)
        XCTAssertThrowsError(try DocumentFile.save("draft", to: url, encoding: .utf8,
            expectedSnapshot: file.diskSnapshot, beforeNewFilePublish: nil, beforeReplacement: {
                try manager.moveItem(at: parent, to: moved)
                try manager.createDirectory(at: parent, withIntermediateDirectories: false)
                try Data("replacement".utf8).write(to: url)
            })) {
            XCTAssertEqual($0 as? DocumentFileError, .externalConflict(url))
        }
        XCTAssertEqual(try Data(contentsOf: url), Data("replacement".utf8))
        XCTAssertEqual(try Data(contentsOf: moved.appendingPathComponent("file")), Data("source".utf8))
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: moved.path), ["file"])
    }
}
