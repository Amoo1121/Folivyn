import Darwin
import Foundation

/// Publish through an owned temporary in the destination directory. New
/// names require exclusive publication. Replacement additionally verifies
/// the original descriptor, permissions and metadata before the final rename.
enum AtomicDocumentWriter {
    static func write(_ data: Data, to target: URL, beforePublish: (() throws -> Void)? = nil) throws {
        try publish(to: target, beforePublish: beforePublish) { file in
            try writeBytes(data, to: file)
        }
    }

    /// Exporting a buffer larger than the edit budget must not allocate another
    /// complete encoded document. Only publish after all chunks have succeeded.
    static func export(_ text: String, encoding: TextFileEncoding, to target: URL) throws {
        try Task.checkCancellation()
        try publish(to: target, beforePublish: { try Task.checkCancellation() }) { file in
            let chunkLimit = 64 * 1024
            var chunk = Array(encoding.byteOrderMark)
            chunk.reserveCapacity(chunkLimit)
            func flush() throws {
                try Task.checkCancellation()
                try writeBytes(chunk, to: file)
                chunk.removeAll(keepingCapacity: true)
            }
            switch encoding {
            case .utf8, .utf8BOM:
                for byte in text.utf8 {
                    chunk.append(byte)
                    if chunk.count == chunkLimit { try flush() }
                }
            case .utf16LittleEndianBOM, .utf16BigEndianBOM:
                for unit in text.utf16 {
                    let low = UInt8(truncatingIfNeeded: unit)
                    let high = UInt8(unit >> 8)
                    chunk.append(encoding == .utf16LittleEndianBOM ? low : high)
                    chunk.append(encoding == .utf16LittleEndianBOM ? high : low)
                    if chunk.count == chunkLimit { try flush() }
                }
            }
            try flush()
        }
    }

    static func replace(_ data: Data, at target: URL, original source: ReplacementSource,
                        beforePublish: (() throws -> Void)? = nil) throws {
        try publish(to: target, replacing: source, beforePublish: beforePublish) { file in
            try writeBytes(data, to: file)
            try source.copyMetadata(to: file)
        }
    }

    private static func publish(to target: URL, replacing source: ReplacementSource? = nil,
                                beforePublish: (() throws -> Void)? = nil,
                                contents: (Int32) throws -> Void) throws {
        guard target.isFileURL, !target.path.utf8.contains(0) else {
            throw DocumentFileError.invalidURL(target)
        }
        let parent = target.deletingLastPathComponent()
        let directory = parent.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_SEARCH | O_NOFOLLOW | O_CLOEXEC) } ?? -1
        }
        guard directory >= 0 else { throw systemError() }
        defer { _ = Darwin.close(directory) }

        try source?.validate(in: directory)

        let temporary = ".folivyn-\(UUID().uuidString).tmp"
        // O_EXCL establishes ownership of this temporary name. Standard creation
        // permissions are filtered by the process umask and parent inheritance.
        let mode: mode_t = source == nil ? 0o666 : 0o600
        let file = openat(directory, temporary, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
        guard file >= 0 else { throw systemError() }
        var published = false
        defer {
            if !published { removeOwnedTemporary(file, named: temporary, in: directory) }
            _ = Darwin.close(file)
        }

        var created = stat()
        guard fstat(file, &created) == 0 else { throw systemError() }
        guard created.st_mode & S_IFMT == S_IFREG, created.st_uid == geteuid(), created.st_nlink == 1 else {
            throw systemError(EPERM)
        }
        try contents(file)
        while fsync(file) != 0 {
            if errno != EINTR { throw systemError() }
        }
        try beforePublish?()

        // Refuse a changed temporary name rather than publishing someone else's
        // entry. Cleanup uses the same descriptor identity and never recurses.
        guard ownsTemporary(file, named: temporary, in: directory) else { throw systemError(ESTALE) }
        // A directory descriptor stays valid across moves. Without checking
        // the selected path, a new save could succeed in a different folder.
        var opened = stat(), selected = stat()
        guard fstat(directory, &opened) == 0, lstat(parent.path, &selected) == 0,
              selected.st_mode & S_IFMT == S_IFDIR,
              opened.st_dev == selected.st_dev, opened.st_ino == selected.st_ino else {
            throw DocumentFileError.externalConflict(target)
        }
        try source?.validate(in: directory)
        let flags: UInt32 = source == nil ? UInt32(RENAME_EXCL) : 0
        let result = renameatx_np(directory, temporary, directory, target.lastPathComponent, flags)
        if result != 0 {
            let failure = errno
            if failure == EEXIST { throw DocumentFileError.externalConflict(target) }
            // Never retry an exclusive publication with a replacing rename.
            throw systemError(failure)
        }
        published = true
    }

    private static func writeBytes(_ data: some ContiguousBytes, to file: Int32) throws {
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(file, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw systemError(count == 0 ? EIO : errno) }
                offset += count
            }
        }
    }

    private static func ownsTemporary(_ file: Int32, named name: String, in directory: Int32) -> Bool {
        var descriptor = stat()
        var entry = stat()
        return fstat(file, &descriptor) == 0 &&
            fstatat(directory, name, &entry, AT_SYMLINK_NOFOLLOW) == 0 &&
            descriptor.st_dev == entry.st_dev && descriptor.st_ino == entry.st_ino &&
            entry.st_mode & S_IFMT == S_IFREG && entry.st_uid == geteuid() && entry.st_nlink == 1
    }

    private static func removeOwnedTemporary(_ file: Int32, named name: String, in directory: Int32) {
        if ownsTemporary(file, named: name, in: directory) { _ = unlinkat(directory, name, 0) }
    }

    private static func systemError(_ code: Int32 = errno) -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(code))
    }
}
