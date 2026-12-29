import AppKit
import EditorCore

/// A choice made before confirmation. A nil snapshot means that the name
/// must remain unoccupied. It never authorizes an unconditional overwrite.
struct SaveRequest: Sendable {
    let url: URL
    let encoding: TextFileEncoding
    let expectedSnapshot: DiskSnapshot?
}

enum DocumentOperationError: Error, Equatable {
    case busy
    case openDestination(String)
    case originalDestination
}

@MainActor
enum DocumentOperations {
    static func isReady(_ session: EditorSession) -> Bool {
        !session.isReadOnly && !session.lineEditPending && !session.textView.hasMarkedText()
            && session.presentation?.csv?.hasPendingCellEdit != true
    }

    /// Recheck identity after the native panel has finished. An open document
    /// always keeps its original expectation, even if the panel observed newer bytes.
    static func validate(_ request: SaveRequest, for session: EditorSession,
                         among sessions: [EditorSession], copy: Bool) throws -> SaveRequest {
        guard isReady(session), sessions.contains(where: { $0 === session }) else {
            throw DocumentOperationError.busy
        }
        let canonical = try LocalDocumentURL.resolve(request.url)
        guard canonical == request.url else { throw DocumentFileError.externalConflict(request.url) }
        // Imported and restored texts are independent drafts. The first Save
        // requires an absent name even if a system panel confirmed Replace.
        if session.requiresNewFile,
           request.expectedSnapshot != nil || canonical.path == session.recoveryOriginPath {
            throw DocumentOperationError.originalDestination
        }
        if let other = sessions.first(where: { $0 !== session && $0.documentURL == canonical }) {
            throw DocumentOperationError.openDestination(other.name)
        }
        if let original = session.file, canonical == original.url {
            guard !copy else { throw DocumentOperationError.originalDestination }
            return SaveRequest(url: original.url, encoding: request.encoding, expectedSnapshot: original.diskSnapshot)
        }
        return request
    }

    @discardableResult
    static func save(_ request: SaveRequest, for session: EditorSession,
                     among sessions: [EditorSession], copy: Bool = false) throws -> LoadedTextFile {
        do {
            let checked = try validate(request, for: session, among: sessions, copy: copy)
            let saved = try DocumentFile.save(session.textView.string, to: checked.url,
                encoding: checked.encoding, expectedSnapshot: checked.expectedSnapshot)
            if !copy { session.acceptSaved(saved) }
            return saved
        } catch DocumentFileError.externalConflict(let url) {
            if request.url == session.documentURL {
                session.diskChanged = true
                session.changed?()
            }
            throw DocumentFileError.externalConflict(url)
        }
    }

    /// No result of an export can be mistaken for an accepted save. Capture
    /// immutable source text before leaving the main actor.
    static func prepareExport(_ request: SaveRequest, for session: EditorSession,
                              among sessions: [EditorSession]) throws -> DocumentExport {
        guard request.expectedSnapshot == nil else { throw DocumentFileError.externalConflict(request.url) }
        let checked = try validate(request, for: session, among: sessions, copy: true)
        return DocumentExport(text: session.textView.string, url: checked.url, encoding: checked.encoding)
    }
}

struct DocumentExport: Sendable {
    let text: String
    let url: URL
    let encoding: TextFileEncoding

    func write() throws {
        try DocumentFile.exportCopy(text, to: url, encoding: encoding)
    }
}
