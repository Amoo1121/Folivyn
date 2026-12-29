import Foundation

/// A file URL can still contain an authority, a relative path or encoded
/// separators. Validate before standardizing, which may erase this evidence.
public enum LocalDocumentURL {
    public static func accepts(_ url: URL) -> Bool {
        guard url.isFileURL, url.path.hasPrefix("/"),
              url.host == nil || url.host == "" || url.host?.lowercased() == "localhost",
              url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil else { return false }
        let path = url.path(percentEncoded: true)
        return !path.contains("%00") && !path.contains("%2F") && !path.contains("%2f")
    }

    public static func resolve(_ url: URL) throws -> URL {
        guard accepts(url) else { throw DocumentFileError.invalidURL(url) }
        return url.standardizedFileURL.resolvingSymlinksInPath()
    }

    /// Resolving an entire missing path can leave even its existing parent
    /// unresolved. Keep the same spelling before and after the first save.
    /// Exclusive exports must never follow a link at the final name.
    public static func destination(_ url: URL, followingFinalLink: Bool = true) throws -> URL {
        guard accepts(url) else { throw DocumentFileError.invalidURL(url) }
        let path = url.standardizedFileURL
        guard !path.hasDirectoryPath, !path.lastPathComponent.isEmpty else {
            throw DocumentFileError.notRegularFile(path)
        }
        let directory = path.deletingLastPathComponent().resolvingSymlinksInPath()
        let target = directory.appendingPathComponent(path.lastPathComponent, isDirectory: false)
        return followingFinalLink ? target.resolvingSymlinksInPath() : target
    }
}
