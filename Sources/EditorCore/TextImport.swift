import Foundation

/// Explicit input choices. None are guessed by Open, Reload or Quick Look.
/// Keep them separate from the encodings the editor can save and auto-detect.
public enum TextImportEncoding: String, CaseIterable, Sendable {
    case gb18030 = "GB18030"
    case gbk = "GBK"
    case utf16LittleEndian = "UTF-16 LE"
    case utf16BigEndian = "UTF-16 BE"

    private var codec: String.Encoding {
        switch self {
        case .gb18030, .gbk:
            let id = self == .gb18030 ? CFStringEncodings.GB_18030_2000 : .GBK_95
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(id.rawValue)))
        case .utf16LittleEndian: return .utf16LittleEndian
        case .utf16BigEndian: return .utf16BigEndian
        }
    }

    func decode(_ bytes: Data) throws -> String {
        guard !bytes.starts(with: [0xFF, 0xFE]), !bytes.starts(with: [0xFE, 0xFF]),
              !bytes.starts(with: [0xEF, 0xBB, 0xBF]) else {
            throw DocumentFileError.importHasSignature
        }
        // A successful decode alone does not imply reversibility. For example,
        // a one-byte euro sign can re-encode as a different two-byte sequence.
        let encoding = codec
        guard let text = String(data: bytes, encoding: encoding),
              text.data(using: encoding, allowLossyConversion: false) == bytes else {
            throw DocumentFileError.importMismatch(rawValue)
        }
        guard !TextPreview.hasBinaryControls(text) else { throw TextPreviewError.binaryContent }
        guard text.utf8.count <= DocumentFile.maximumReadBytes else {
            throw DocumentFileError.importTooLarge
        }
        return text
    }
}

/// A display hint and an immutable source. This result deliberately carries
/// no disk snapshot and cannot serve as a save or reload authorization.
public struct ImportedText: Sendable {
    public let origin: URL
    public let text: String
    public let encoding: TextImportEncoding
}
