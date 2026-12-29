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
        self.destination = destination
        byteCount = data.count
        digest = Data(SHA256.hash(data: data))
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

    /// Internal checkpoints exercise replacement before open and growth after
    /// descriptor validation without adding a public testing API.
    static func read(_ url: URL, beforeOpen: (() throws -> Void)?,
                     afterValidation: (() throws -> Void)? = nil) throws -> LoadedTextFile {
        let target = try LocalDocumentURL.resolve(url)
        let data = try readBytes(target, beforeOpen: beforeOpen, afterValidation: afterValidation)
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
            return DiskSnapshot(try readBytes(target), at: target)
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

    /// An internal checkpoint lets tests create a competing destination after validation.
    /// Production callers always use the public entry point without a checkpoint.
    static func save(
        _ text: String,
        to url: URL,
        encoding: TextFileEncoding,
        expectedSnapshot: DiskSnapshot? = nil,
        overwriteExternalChanges: Bool = false,
        beforeNewFilePublish: (() throws -> Void)?,
        beforeReplacement: (() throws -> Void)? = nil
    ) throws -> LoadedTextFile {
        let target = try LocalDocumentURL.resolve(url)
        if let expectedSnapshot, expectedSnapshot.destination != target {
            throw DocumentFileError.externalConflict(url)
        }
        try encoding.validatePrefix(of: text)
        let byteCount = encoding.byteCount(for: text)
        guard byteCount <= maximumReadBytes else {
            throw DocumentFileError.tooLarge(actualBytes: Int64(byteCount), limitBytes: maximumReadBytes)
        }
        let data = encode(text, encoding: encoding)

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
        guard LocalDocumentURL.accepts(url), !url.hasDirectoryPath, !url.lastPathComponent.isEmpty else {
            throw DocumentFileError.invalidURL(url)
        }
        try encoding.validatePrefix(of: text)
        // Resolve the directory only. Exclusive publication must reject a link
        // at the final name, including a dangling link to a missing destination.
        let parent = try LocalDocumentURL.resolve(url.deletingLastPathComponent())
        let target = parent.appendingPathComponent(url.lastPathComponent, isDirectory: false)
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

    private static func readBytes(_ url: URL, beforeOpen: (() throws -> Void)? = nil,
                                  afterValidation: (() throws -> Void)? = nil) throws -> Data {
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
            return try RegularFileReader.withFile(at: url) { handle, size in
                try readDocument(handle, size: size, afterValidation: afterValidation)
            }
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
        guard size <= Int64(maximumReadBytes) else {
            throw DocumentFileError.tooLarge(actualBytes: size, limitBytes: maximumReadBytes)
        }
        try afterValidation?()
        var data = Data()
        data.reserveCapacity(Int(size))
        // Bound the actual read too: metadata can become stale while another process writes.
        while let chunk = try handle.read(upToCount: min(1_024 * 1_024, maximumReadBytes + 1 - data.count)),
              !chunk.isEmpty {
            data.append(chunk)
            guard data.count <= maximumReadBytes else {
                throw DocumentFileError.tooLarge(actualBytes: Int64(data.count), limitBytes: maximumReadBytes)
            }
        }
        return data
    }

    private static func decode(_ data: Data) throws -> (text: String, encoding: TextFileEncoding) {
        // A UTF-16 LE file may begin with U+0000, which shares the UTF-32 LE
        // signature. Prefer the explicitly supported UTF-16 representation;
        // every accepted byte sequence must survive an unchanged save exactly.
        if data.starts(with: [0xFF, 0xFE]) {
            return (try decodeUTF16(Array(data.dropFirst(2)), littleEndian: true), .utf16LittleEndianBOM)
        }
        if data.starts(with: [0xFE, 0xFF]) {
            return (try decodeUTF16(Array(data.dropFirst(2)), littleEndian: false), .utf16BigEndianBOM)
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

    private static func decodeUTF16(_ bytes: [UInt8], littleEndian: Bool) throws -> String {
        guard bytes.count.isMultiple(of: 2) else { throw DocumentFileError.invalidTextEncoding }
        var units = [UInt16]()
        units.reserveCapacity(bytes.count / 2)
        for index in stride(from: 0, to: bytes.count, by: 2) {
            let first = UInt16(bytes[index])
            let second = UInt16(bytes[index + 1])
            units.append(littleEndian ? first | (second << 8) : (first << 8) | second)
        }
        // String(decoding:as:) repairs invalid sequences, so validate surrogates first.
        var index = 0
        while index < units.count {
            let unit = units[index]
            if (0xD800...0xDBFF).contains(unit) {
                guard index + 1 < units.count, (0xDC00...0xDFFF).contains(units[index + 1]) else {
                    throw DocumentFileError.invalidTextEncoding
                }
                index += 2
            } else {
                guard !(0xDC00...0xDFFF).contains(unit) else { throw DocumentFileError.invalidTextEncoding }
                index += 1
            }
        }
        return String(decoding: units, as: UTF16.self)
    }

    private static func encode(_ text: String, encoding: TextFileEncoding) -> Data {
        switch encoding {
        case .utf8:
            return Data(text.utf8)
        case .utf8BOM:
            return encoding.byteOrderMark + Data(text.utf8)
        case .utf16LittleEndianBOM, .utf16BigEndianBOM:
            let littleEndian = encoding == .utf16LittleEndianBOM
            var data = encoding.byteOrderMark
            data.reserveCapacity(2 + text.utf16.count * 2)
            for unit in text.utf16 {
                let low = UInt8(truncatingIfNeeded: unit)
                let high = UInt8(truncatingIfNeeded: unit >> 8)
                data.append(littleEndian ? low : high)
                data.append(littleEndian ? high : low)
            }
            return data
        }
    }
}
