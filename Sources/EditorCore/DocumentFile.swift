import CryptoKit
import Foundation

/// Supports encodings that can be detected safely without guessing.
public enum TextFileEncoding: String, CaseIterable, Sendable {
    case utf8
    case utf8BOM
    case utf16LittleEndianBOM
    case utf16BigEndianBOM

    var byteOrderMark: Data {
        switch self {
        case .utf8: return Data()
        case .utf8BOM: return Data([0xEF, 0xBB, 0xBF])
        case .utf16LittleEndianBOM: return Data([0xFF, 0xFE])
        case .utf16BigEndianBOM: return Data([0xFE, 0xFF])
        }
    }

    func byteCount(for text: String) -> Int {
        switch self {
        case .utf8, .utf8BOM: return text.utf8.count + byteOrderMark.count
        case .utf16LittleEndianBOM, .utf16BigEndianBOM: return text.utf16.count * 2 + byteOrderMark.count
        }
    }

    public var displayName: String {
        switch self {
        case .utf8: return "UTF-8"
        case .utf8BOM: return "UTF-8 BOM"
        case .utf16LittleEndianBOM: return "UTF-16 LE BOM"
        case .utf16BigEndianBOM: return "UTF-16 BE BOM"
        }
    }

    func validatePrefix(of text: String) throws {
        // A bare UTF-8 stream starting with this scalar would reopen with
        // its first character consumed as a file signature.
        if self == .utf8 && text.unicodeScalars.first == "\u{FEFF}" {
            throw DocumentFileError.ambiguousUTF8Prefix
        }
    }
}

/// A path-bound byte snapshot. Touching or atomically replacing a file with
/// identical bytes at its original path is fine. Redirecting that path is not.
public struct DiskSnapshot: Equatable, Sendable {
    public let byteCount: Int
    fileprivate let destination: URL
    private let digest: Data

    fileprivate init(_ data: Data, at destination: URL) {
        self.init(at: destination, byteCount: data.count, digest: SHA256.hash(data: data))
    }

    fileprivate init(at destination: URL, byteCount: Int, digest: SHA256.Digest) {
        self.destination = destination
        self.byteCount = byteCount
        self.digest = Data(digest)
    }
}

public struct LoadedTextFile: Sendable {
    /// Absolute, standardized URL with symbolic links resolved to their target.
    public let url: URL
    public let text: String
    public let encoding: TextFileEncoding
    public let diskSnapshot: DiskSnapshot
}

public enum DocumentFileError: Error, LocalizedError, Equatable {
    case invalidURL(URL)
    case fileNotFound(URL)
    case notRegularFile(URL)
    case tooLarge(actualBytes: Int64, limitBytes: Int)
    case unsupportedEncoding
    case invalidTextEncoding
    case ambiguousUTF8Prefix
    case importHasSignature
    case importMismatch(String)
    case importTooLarge
    case externalConflict(URL)
    case multipleHardLinks(URL)
    case readFailed(URL, reason: String)
    case saveFailed(URL, reason: String)

    public var errorDescription: String? {
        message(in: CoreLocalization.bundle)
    }

    /// Keeps resource selection explicit so each shipped translation can be verified.
    func message(in bundle: Bundle) -> String {
        switch self {
        case .invalidURL:
            return CoreLocalization.string("file.error.localOnly", bundle: bundle)
        case .fileNotFound(let url):
            return CoreLocalization.string("file.error.notFound", bundle: bundle, arguments: [url.lastPathComponent])
        case .notRegularFile:
            return CoreLocalization.string("file.error.notRegularFile", bundle: bundle)
        case .tooLarge(_, let limit):
            return CoreLocalization.string("file.error.tooLarge", bundle: bundle, arguments: [limit / 1_024 / 1_024])
        case .unsupportedEncoding:
            return CoreLocalization.string("file.error.unsupportedEncoding", bundle: bundle)
        case .invalidTextEncoding:
            return CoreLocalization.string("file.error.invalidTextEncoding", bundle: bundle)
        case .ambiguousUTF8Prefix:
            return CoreLocalization.string("file.error.ambiguousUTF8Prefix", bundle: bundle)
        case .importHasSignature:
            return CoreLocalization.string("file.error.importHasSignature", bundle: bundle)
        case .importMismatch(let name):
            return CoreLocalization.string("file.error.importMismatch", bundle: bundle, arguments: [name])
        case .importTooLarge:
            return CoreLocalization.string("file.error.importTooLarge", bundle: bundle,
                                           arguments: [DocumentFile.maximumReadBytes / 1_024 / 1_024])
        case .externalConflict(let url):
            return CoreLocalization.string("file.error.externalConflict", bundle: bundle, arguments: [url.lastPathComponent])
        case .multipleHardLinks:
            return CoreLocalization.string("file.error.multipleHardLinks", bundle: bundle)
        case .readFailed(_, let reason):
            return CoreLocalization.string("file.error.readFailed", bundle: bundle, arguments: [reason])
        case .saveFailed(_, let reason):
            return CoreLocalization.string("file.error.saveFailed", bundle: bundle, arguments: [reason])
        }
    }
}

/// Local file I/O only. No networking, downloaded codecs, or third-party dependencies.
public enum DocumentFile {
    public static let maximumReadBytes = 10 * 1_024 * 1_024

    public static func read(_ url: URL) throws -> LoadedTextFile {
        try read(url, beforeOpen: nil)
    }

    public static func importText(_ url: URL, as encoding: TextImportEncoding) throws -> ImportedText {
        let target = try LocalDocumentURL.resolve(url)
        let bytes = try withDocument(at: target) { handle, size in
            try readDocument(handle, size: size)
        }
        try Task.checkCancellation()
        let text = try encoding.decode(bytes)
        return ImportedText(origin: target, text: text, encoding: encoding)
    }

    /// Internal checkpoints exercise replacement before open and growth after
    /// descriptor validation without adding a public testing API.
    static func read(_ url: URL, beforeOpen: (() throws -> Void)?,
                     afterValidation: (() throws -> Void)? = nil) throws -> LoadedTextFile {
        let target = try LocalDocumentURL.resolve(url)
        let data = try withDocument(at: target, beforeOpen: beforeOpen) { handle, size in
            try readDocument(handle, size: size, afterValidation: afterValidation)
        }
        let decoded = try decode(data)
        return LoadedTextFile(
            url: target,
            text: decoded.text,
            encoding: decoded.encoding,
            diskSnapshot: DiskSnapshot(data, at: target)
        )
    }

    /// Captures an existing destination without decoding it as editable text.
    /// Uses the same bounded regular-file read as Open. Absence remains an
    /// explicit expectation; callers must not reinterpret it as overwrite consent.
    public static func snapshotIfPresent(_ url: URL) throws -> DiskSnapshot? {
        let target = try LocalDocumentURL.resolve(url)
        do {
            return try withDocument(at: target) { handle, size in
                var digest = SHA256()
                let count = try readChunks(handle, size: size) { digest.update(data: $0) }
                return DiskSnapshot(at: target, byteCount: count, digest: digest.finalize())
            }
        } catch DocumentFileError.fileNotFound {
            return nil
        }
    }

    /// Pass the snapshot returned by the most recent successful read/save.
    /// A nil snapshot is for new destinations: existing destinations need explicit overwrite.
    /// New destinations without overwrite consent are published only if still absent.
    /// Existing files are replaced using same-directory staging and descriptor
    /// checks. A separate writer can still race the final check and rename.
    public static func save(
        _ text: String,
        to url: URL,
        encoding: TextFileEncoding,
        expectedSnapshot: DiskSnapshot? = nil,
        overwriteExternalChanges: Bool = false
    ) throws -> LoadedTextFile {
        try save(text, to: url, encoding: encoding, expectedSnapshot: expectedSnapshot,
                 overwriteExternalChanges: overwriteExternalChanges, beforeNewFilePublish: nil)
    }

    /// A panel already resolved the destination. A newly discovered alias
    /// must not silently redirect even a save with an absent-file expectation.
    package static func save(_ text: String, toConfirmedURL url: URL, encoding: TextFileEncoding,
                             expectedSnapshot: DiskSnapshot?) throws -> LoadedTextFile {
        try Task.checkCancellation()
        return try save(text, to: url, encoding: encoding, expectedSnapshot: expectedSnapshot,
                        beforeNewFilePublish: { try Task.checkCancellation() },
                        beforeReplacement: { try Task.checkCancellation() }, requireConfirmedPath: true)
    }

    /// Check cancellation or inject a competing destination immediately before publication.
    static func save(
        _ text: String,
        to url: URL,
        encoding: TextFileEncoding,
        expectedSnapshot: DiskSnapshot? = nil,
        overwriteExternalChanges: Bool = false,
        beforeNewFilePublish: (() throws -> Void)?,
        beforeReplacement: (() throws -> Void)? = nil,
        requireConfirmedPath: Bool = false
    ) throws -> LoadedTextFile {
        let target = try LocalDocumentURL.destination(url)
        if requireConfirmedPath, target != url { throw DocumentFileError.externalConflict(url) }
        if let expectedSnapshot, expectedSnapshot.destination != target {
            throw DocumentFileError.externalConflict(url)
        }
        try encoding.validatePrefix(of: text)
        let data = try encode(text, encoding: encoding)

        let existingAttributes = try attributesIfPresent(target)
        if let attributes = existingAttributes {
            try requireRegularFile(attributes, url: target)
            if (attributes[.referenceCount] as? NSNumber)?.intValue ?? 1 > 1 {
                throw DocumentFileError.multipleHardLinks(target)
            }
        }

        do {
            if existingAttributes == nil {
                guard expectedSnapshot == nil || overwriteExternalChanges else {
                    throw DocumentFileError.externalConflict(target)
                }
                try AtomicDocumentWriter.write(data, to: target, beforePublish: beforeNewFilePublish)
            } else {
                guard expectedSnapshot != nil || overwriteExternalChanges else {
                    throw DocumentFileError.externalConflict(target)
                }
                try RegularFileReader.withFile(at: target) { handle, size in
                    let original = try ReplacementSource(handle: handle, url: target)
                    if let expectedSnapshot, !overwriteExternalChanges {
                        let currentData = try readDocument(handle, size: size)
                        guard DiskSnapshot(currentData, at: target) == expectedSnapshot else {
                            throw DocumentFileError.externalConflict(target)
                        }
                        if currentData == data {
                            try original.validate()
                            return
                        }
                    }
                    try AtomicDocumentWriter.replace(data, at: target, original: original,
                                                     beforePublish: beforeReplacement)
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch DocumentFileError.tooLarge, DocumentFileError.fileNotFound {
            throw DocumentFileError.externalConflict(target)
        } catch let error as DocumentFileError {
            throw error
        } catch {
            throw DocumentFileError.saveFailed(target, reason: error.localizedDescription)
        }
        return LoadedTextFile(url: target, text: text, encoding: encoding, diskSnapshot: DiskSnapshot(data, at: target))
    }

    /// Writes all text to a new file even if it exceeds the editor's read limit.
    /// The destination is never used as a baseline for the editable document.
    public static func exportCopy(_ text: String, to url: URL, encoding: TextFileEncoding) throws {
        let target = try LocalDocumentURL.destination(url, followingFinalLink: false)
        try exportCopy(text, toConfirmedURL: target, encoding: encoding)
    }

    package static func exportCopy(_ text: String, toConfirmedURL target: URL, encoding: TextFileEncoding) throws {
        guard try LocalDocumentURL.destination(target, followingFinalLink: false) == target else {
            throw DocumentFileError.externalConflict(target)
        }
        try encoding.validatePrefix(of: text)
        guard try attributesIfPresent(target) == nil else { throw DocumentFileError.externalConflict(target) }
        do {
            try AtomicDocumentWriter.export(text, encoding: encoding, to: target)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as DocumentFileError {
            throw error
        } catch {
            throw DocumentFileError.saveFailed(target, reason: error.localizedDescription)
        }
    }

    private static func attributesIfPresent(_ url: URL) throws -> [FileAttributeKey: Any]? {
        do {
            return try FileManager.default.attributesOfItem(atPath: url.path)
        } catch {
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain,
               nsError.code == NSFileReadNoSuchFileError || nsError.code == NSFileNoSuchFileError {
                return nil
            }
            throw DocumentFileError.readFailed(url, reason: error.localizedDescription)
        }
    }

    private static func requireRegularFile(_ attributes: [FileAttributeKey: Any], url: URL) throws {
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw DocumentFileError.notRegularFile(url)
        }
    }

    private static func withDocument<Result>(at url: URL, beforeOpen: (() throws -> Void)? = nil,
                                             _ body: (FileHandle, Int64) throws -> Result) throws -> Result {
        guard let attributes = try attributesIfPresent(url) else {
            throw DocumentFileError.fileNotFound(url)
        }
        try requireRegularFile(attributes, url: url)
        let pathSize = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        guard pathSize <= Int64(maximumReadBytes) else {
            throw DocumentFileError.tooLarge(actualBytes: pathSize, limitBytes: maximumReadBytes)
        }

        do {
            try beforeOpen?()
            return try RegularFileReader.withFile(at: url, body)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as DocumentFileError {
            throw error
        } catch {
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain,
               nsError.code == NSFileReadNoSuchFileError || nsError.code == NSFileNoSuchFileError {
                throw DocumentFileError.fileNotFound(url)
            }
            throw DocumentFileError.readFailed(url, reason: error.localizedDescription)
        }
    }

    private static func readDocument(_ handle: FileHandle, size: Int64,
                                     afterValidation: (() throws -> Void)? = nil) throws -> Data {
        var data = Data()
        data.reserveCapacity(Int(min(size, Int64(maximumReadBytes))))
        _ = try readChunks(handle, size: size, afterValidation: afterValidation) { data.append($0) }
        return data
    }

    /// Opening needs the bytes. Watchers and destination checks need only
    /// their length and digest. Enforce the same bound even if the file grows.
    private static func readChunks(_ handle: FileHandle, size: Int64,
                                   afterValidation: (() throws -> Void)? = nil,
                                   consume: (Data) -> Void) throws -> Int {
        guard size <= Int64(maximumReadBytes) else {
            throw DocumentFileError.tooLarge(actualBytes: size, limitBytes: maximumReadBytes)
        }
        try afterValidation?()
        var count = 0
        while true {
            try Task.checkCancellation()
            let remaining = maximumReadBytes + 1 - count
            guard let chunk = try handle.read(upToCount: min(1_024 * 1_024, remaining)),
                  !chunk.isEmpty else { return count }
            count += chunk.count
            guard count <= maximumReadBytes else {
                throw DocumentFileError.tooLarge(actualBytes: Int64(count), limitBytes: maximumReadBytes)
            }
            consume(chunk)
        }
    }

    private static func decode(_ data: Data) throws -> (text: String, encoding: TextFileEncoding) {
        // A UTF-16 LE file may begin with U+0000, which shares the UTF-32 LE
        // signature. Prefer the explicitly supported UTF-16 representation;
        // every accepted byte sequence must survive an unchanged save exactly.
        if data.starts(with: [0xFF, 0xFE]) {
            return (try decodeUTF16(data.dropFirst(2), using: .utf16LittleEndian), .utf16LittleEndianBOM)
        }
        if data.starts(with: [0xFE, 0xFF]) {
            return (try decodeUTF16(data.dropFirst(2), using: .utf16BigEndian), .utf16BigEndianBOM)
        }
        let hasBOM = data.starts(with: [0xEF, 0xBB, 0xBF])
        let payload = data.dropFirst(hasBOM ? 3 : 0)
        // Foundation's UTF-8 initializer can consume another BOM. Swift
        // keeps the leading scalar, and checking the bytes rejects repairs.
        let text = String(decoding: payload, as: UTF8.self)
        guard Data(text.utf8) == payload else {
            throw DocumentFileError.invalidTextEncoding
        }
        return (text, hasBOM ? .utf8BOM : .utf8)
    }

    private static func decodeUTF16(_ payload: Data, using codec: String.Encoding) throws -> String {
        // Foundation can ignore an odd trailing byte. Reject that explicitly
        // and require a byte-exact round trip, including noncharacters and
        // leading U+FEFF in the payload. Never guess endianness here.
        guard payload.count.isMultiple(of: 2),
              let text = String(data: payload, encoding: codec),
              text.data(using: codec, allowLossyConversion: false) == payload else {
            throw DocumentFileError.invalidTextEncoding
        }
        return text
    }

    private static func checkSize(_ text: String, encoding: TextFileEncoding) throws {
        let byteCount = encoding.byteCount(for: text)
        guard byteCount <= maximumReadBytes else {
            throw DocumentFileError.tooLarge(actualBytes: Int64(byteCount), limitBytes: maximumReadBytes)
        }
    }

    private static func encode(_ text: String, encoding: TextFileEncoding) throws -> Data {
        if (encoding == .utf8 || encoding == .utf8BOM), !text.isContiguousUTF8 {
            return try encodeBridgedUTF8(text, encoding: encoding)
        }
        try checkSize(text, encoding: encoding)
        switch encoding {
        case .utf8:
            return Data(text.utf8)
        case .utf8BOM:
            return encoding.byteOrderMark + Data(text.utf8)
        case .utf16LittleEndianBOM, .utf16BigEndianBOM:
            let codec: String.Encoding = encoding == .utf16LittleEndianBOM ? .utf16LittleEndian : .utf16BigEndian
            guard let payload = text.data(using: codec, allowLossyConversion: false),
                  payload.count == text.utf16.count * 2 else {
                throw DocumentFileError.invalidTextEncoding
            }
            return encoding.byteOrderMark + payload
        }
    }

    /// TextKit supplies UTF-16-backed strings. Counting UTF-8 bytes first
    /// would transcode the source again. Write once into a bounded buffer
    /// with no loss byte and no implicit signature. Never return a prefix.
    private static func encodeBridgedUTF8(_ text: String, encoding: TextFileEncoding) throws -> Data {
        let source = text as CFString
        let length = CFStringGetLength(source)
        let mark = encoding.byteOrderMark
        guard length > 0 else { return mark }
        // A UTF-16 unit needs at most three bytes. Cap the input before
        // multiplying, even when a draft already exceeds the save limit.
        let budget = maximumReadBytes - mark.count
        let capacity = min(budget, min(length, budget) * 3)
        var result = Data(count: mark.count + capacity)
        if !mark.isEmpty { result.replaceSubrange(0..<mark.count, with: mark) }
        var used = 0
        let consumed = result.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            CFStringGetBytes(source, CFRangeMake(0, length), CFStringBuiltInEncodings.UTF8.rawValue,
                             0, false, bytes.bindMemory(to: UInt8.self).baseAddress! + mark.count, capacity, &used)
        }
        guard consumed == length else {
            // Count precisely only on failure, for the size error and Export action.
            try checkSize(text, encoding: encoding)
            throw DocumentFileError.invalidTextEncoding
        }
        result.count = mark.count + used
        return result
    }
}
