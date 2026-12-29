import Foundation
import EditorCore

/// Classification follows strict decoding. Encoding-valid control data still
/// gets a read-only fallback; it is never repaired into an editable document.
enum FileOpeningDecision {
    case editable(LoadedTextFile)
    case preview(URL)

    /// A reload must not silently adopt a different document if the path
    /// now resolves through a new symlink. Open can still follow the new link.
    static func reload(_ file: LoadedTextFile) throws -> FileOpeningDecision {
        guard file.url.resolvingSymlinksInPath() == file.url else {
            throw DocumentFileError.externalConflict(file.url)
        }
        let result = try open(file.url)
        if case .editable(let updated) = result, updated.url != file.url {
            throw DocumentFileError.externalConflict(file.url)
        }
        return result
    }

    static func open(_ url: URL) throws -> FileOpeningDecision {
        do {
            let loaded = try DocumentFile.read(url)
            if loaded.text.unicodeScalars.contains(where: { scalar in
                switch scalar.value { case 0...8, 11, 14...31: return true; default: return false }
            }) { return .preview(loaded.url) }
            return .editable(loaded)
        } catch DocumentFileError.tooLarge, DocumentFileError.invalidTextEncoding, DocumentFileError.unsupportedEncoding {
            return .preview(url.standardizedFileURL.resolvingSymlinksInPath())
        }
    }
}
