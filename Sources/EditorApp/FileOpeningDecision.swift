import Foundation
import EditorCore

/// Classification follows strict decoding. Encoding-valid control data still
/// gets a read-only fallback; it is never repaired into an editable document.
enum FileOpeningDecision: Sendable {
    enum PreviewReason: Sendable { case longLine, fileSize, encoding, controlCharacters }

    case editable(LoadedTextFile, horizontal: Bool)
    case preview(URL, reason: PreviewReason)

    var url: URL {
        switch self {
        case .editable(let loaded, _): return loaded.url
        case .preview(let url, _): return url
        }
    }

    @MainActor
    func makeSession() -> EditorSession {
        switch self {
        case .editable(let file, let horizontal): return EditorSession(file: file, longLines: horizontal)
        case .preview(let url, let reason): return EditorSession(readOnlyURL: url, previewReason: reason)
        }
    }

    /// A reload must not silently adopt a different document if the path
    /// now resolves through a new symlink. Open can still follow the new link.
    static func reload(_ file: LoadedTextFile) throws -> FileOpeningDecision {
        guard file.url.resolvingSymlinksInPath() == file.url else {
            throw DocumentFileError.externalConflict(file.url)
        }
        let result = try open(file.url)
        if result.url != file.url {
            throw DocumentFileError.externalConflict(file.url)
        }
        return result
    }

    static func open(_ url: URL) throws -> FileOpeningDecision {
        do {
            let loaded = try DocumentFile.read(url)
            if loaded.text.unicodeScalars.contains(where: { scalar in
                switch scalar.value { case 0...8, 11, 14...31: return true; default: return false }
            }) { return .preview(loaded.url, reason: .controlCharacters) }
            let layout = TextLayoutBudget.layout(for: loaded.text)
            guard layout != .preview else { return .preview(loaded.url, reason: .longLine) }
            return .editable(loaded, horizontal: layout == .horizontal)
        } catch DocumentFileError.tooLarge {
            return .preview(url.standardizedFileURL.resolvingSymlinksInPath(), reason: .fileSize)
        } catch DocumentFileError.invalidTextEncoding, DocumentFileError.unsupportedEncoding {
            return .preview(url.standardizedFileURL.resolvingSymlinksInPath(), reason: .encoding)
        }
    }
}
