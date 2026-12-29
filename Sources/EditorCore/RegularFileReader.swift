import Darwin
import Foundation

/// The document reader and both preview hosts must validate the same object
/// that supplies bytes. Callers resolve an intentionally opened link once.
enum RegularFileReader {
    static func withFile<Result>(at url: URL, _ read: (FileHandle, Int64) throws -> Result) throws -> Result {
        guard url.isFileURL, !url.path.utf8.contains(0) else { throw DocumentFileError.invalidURL(url) }
        // A FIFO substituted after path validation cannot wait for a writer.
        // A substituted final symlink cannot redirect us to a different file.
        let descriptor = url.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC) } ?? -1
        }
        guard descriptor >= 0 else { throw failure(url, code: errno) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var opened = stat()
        guard fstat(descriptor, &opened) == 0 else { throw failure(url, code: errno) }
        guard opened.st_mode & S_IFMT == S_IFREG else { throw DocumentFileError.notRegularFile(url) }
        guard opened.st_size >= 0 else { throw failure(url, code: EINVAL) }
        return try read(handle, opened.st_size)
    }

    private static func failure(_ url: URL, code: Int32) -> DocumentFileError {
        if code == ENOENT { return .fileNotFound(url) }
        let reason = NSError(domain: NSPOSIXErrorDomain, code: Int(code)).localizedDescription
        return .readFailed(url, reason: reason)
    }
}
