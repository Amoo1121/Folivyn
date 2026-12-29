import Darwin
import Foundation

/// Holds the same descriptor used for the byte comparison until publication.
/// A normal Save must not follow a new path or silently broaden permissions.
struct ReplacementSource {
    private let handle: FileHandle
    private let url: URL
    private let before: stat

    init(handle: FileHandle, url: URL) throws {
        self.handle = handle
        self.url = url
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0 else { throw Self.failure() }
        guard info.st_mode & S_IFMT == S_IFREG else { throw DocumentFileError.notRegularFile(url) }
        guard info.st_nlink == 1 else { throw DocumentFileError.multipleHardLinks(url) }
        before = info
    }

    func validate(in directory: Int32? = nil) throws {
        var current = stat()
        guard lstat(url.path, &current) == 0,
              current.st_dev == before.st_dev, current.st_ino == before.st_ino,
              current.st_mode == before.st_mode, current.st_nlink == 1,
              current.st_size == before.st_size,
              current.st_ctimespec.tv_sec == before.st_ctimespec.tv_sec,
              current.st_ctimespec.tv_nsec == before.st_ctimespec.tv_nsec,
              current.st_mtimespec.tv_sec == before.st_mtimespec.tv_sec,
              current.st_mtimespec.tv_nsec == before.st_mtimespec.tv_nsec else {
            throw DocumentFileError.externalConflict(url)
        }
        // An unchanged document needs no replacement. Only enforce write
        // permission when the caller is actually staging new contents.
        if let directory {
            var entry = stat()
            guard fstatat(directory, url.lastPathComponent, &entry, AT_SYMLINK_NOFOLLOW) == 0,
                  entry.st_dev == current.st_dev, entry.st_ino == current.st_ino else {
                throw DocumentFileError.externalConflict(url)
            }
            guard faccessat(directory, url.lastPathComponent, W_OK, AT_SYMLINK_NOFOLLOW) == 0 else {
                throw Self.failure()
            }
            let restricted = UInt32(UF_IMMUTABLE | UF_APPEND | UF_COMPRESSED | SF_IMMUTABLE | SF_APPEND | SF_NOUNLINK)
            guard before.st_uid == geteuid(), before.st_flags & restricted == 0,
                  before.st_mode & (S_ISUID | S_ISGID) == 0 else { throw Self.failure(EPERM) }
        }
    }

    func copyMetadata(to replacement: Int32) throws {
        let original = handle.fileDescriptor
        guard fcopyfile(original, replacement, nil, copyfile_flags_t(COPYFILE_METADATA)) == 0 else {
            throw Self.failure()
        }
        // COPYFILE_METADATA also transfers the old mtime. Keep creation time
        // and access time but make the new contents visible to build tools.
        let now = timespec(tv_sec: 0, tv_nsec: Int(UTIME_NOW))
        guard futimens(replacement, [before.st_atimespec, now]) == 0 else { throw Self.failure() }
        var after = stat()
        guard fstat(replacement, &after) == 0 else { throw Self.failure() }
        guard after.st_uid == before.st_uid, after.st_gid == before.st_gid,
              after.st_mode == before.st_mode, after.st_flags == before.st_flags,
              try Self.accessList(original) == Self.accessList(replacement) else { throw Self.failure(EPERM) }
    }

    private static func accessList(_ fd: Int32) throws -> Data? {
        guard let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) else {
            if errno == ENOENT || errno == ENOTSUP { return nil }
            throw failure()
        }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        let count = acl_size(acl)
        guard count >= 0 else { throw failure() }
        var value = Data(count: count)
        let copied = value.withUnsafeMutableBytes { acl_copy_ext($0.baseAddress, acl, count) }
        guard copied == count else { throw failure(EIO) }
        return value
    }

    private static func failure(_ code: Int32 = errno) -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(code))
    }
}
