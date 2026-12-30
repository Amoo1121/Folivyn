import Foundation
import EditorCore
import EditorUI

/// Classification follows strict decoding. Encoding-valid control data still
/// gets a read-only fallback; it is never repaired into an editable document.
enum FileOpeningDecision: Sendable {
    enum PreviewReason: Sendable { case longLine, fileSize, encoding, controlCharacters }

    case editable(LoadedTextFile, horizontal: Bool)
    case preview(URL, reason: PreviewReason)
    case imported(ImportedText, horizontal: Bool)

    var url: URL {
        switch self {
        case .editable(let loaded, _): return loaded.url
        case .preview(let url, _): return url
        case .imported(let input, _): return input.origin
        }
    }

    @MainActor
    func makeSession() -> EditorSession {
        switch self {
        case .editable(let file, let horizontal): return EditorSession(file: file, longLines: horizontal)
        case .preview(let url, let reason): return EditorSession(readOnlyURL: url, previewReason: reason)
        case .imported(let input, let horizontal): return EditorSession(imported: input, horizontal: horizontal)
        }
    }

    static func importCopy(_ url: URL, as encoding: TextImportEncoding) throws -> FileOpeningDecision {
        let input = try DocumentFile.importText(url, as: encoding)
        let layout = TextLayoutBudget.layout(for: input.text)
        guard layout != .preview else { throw ImportError.longLine }
        return .imported(input, horizontal: layout == .horizontal)
    }

    enum ImportError: LocalizedError {
        case longLine
        var errorDescription: String? { L10n.text(.importLongLine) }
    }

    /// A reload must not silently adopt a different document if the path
    /// now resolves through a new symlink. Open can still follow the new link.
    static func reload(_ file: LoadedTextFile) throws -> FileOpeningDecision {
        let resolved = file.url.resolvingSymlinksInPath()
        guard LocalDocumentURL.matches(resolved, path: file.url.path) else {
            throw DocumentFileError.externalConflict(file.url)
        }
        // A case-only rename can change the spelling. A second redirect
        // during the read must still fail, even on a case-insensitive volume.
        let result = try open(file.url)
        if result.url != resolved {
            throw DocumentFileError.externalConflict(file.url)
        }
        return result
    }

    static func open(_ url: URL) throws -> FileOpeningDecision {
        do {
            let loaded = try DocumentFile.read(url)
            if TextPreview.hasBinaryControls(loaded.text) { return .preview(loaded.url, reason: .controlCharacters) }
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
