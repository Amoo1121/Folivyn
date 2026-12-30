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
        session.saveRequest == nil && canCapture(session)
    }

    static func canCapture(_ session: EditorSession) -> Bool {
        !session.isReadOnly && !session.lineEditPending && !session.textView.hasMarkedText()
            && session.presentation?.csv?.hasPendingCellEdit != true
    }

    static func owner(of url: URL, among sessions: [EditorSession], excluding session: EditorSession? = nil) -> EditorSession? {
        sessions.first { $0 !== session && LocalDocumentURL.matches(url, path: $0.documentURL?.path) }
    }

    /// Recheck identity after the native panel has finished. An open document
    /// always keeps its original expectation, even if the panel observed newer bytes.
    static func validate(_ request: SaveRequest, for session: EditorSession,
                         among sessions: [EditorSession], copy: Bool) throws -> SaveRequest {
        guard isReady(session), sessions.contains(where: { $0 === session }) else {
            throw DocumentOperationError.busy
        }
        let canonical = try LocalDocumentURL.destination(request.url)
        guard canonical == request.url else { throw DocumentFileError.externalConflict(request.url) }
        // Imported and restored texts are independent drafts. The first Save
        // requires an absent name even if a system panel confirmed Replace.
        if session.requiresNewFile,
           request.expectedSnapshot != nil || LocalDocumentURL.matches(canonical, path: session.recoveryOriginPath) {
            throw DocumentOperationError.originalDestination
        }
        if let other = owner(of: canonical, among: sessions, excluding: session) {
            throw DocumentOperationError.openDestination(other.name)
        }
        if let original = session.file, LocalDocumentURL.matches(canonical, path: original.url.path) {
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
            let saved = try DocumentFile.save(session.textView.string, toConfirmedURL: checked.url,
                encoding: checked.encoding, expectedSnapshot: checked.expectedSnapshot)
            if !copy { session.acceptSaved(saved) }
            return saved
        } catch DocumentFileError.externalConflict(let url) {
            if url == session.documentURL {
                session.diskChanged = true
                session.changed?(.presentation)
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
        return DocumentExport(text: SavedText(session.textView.string).string, url: checked.url, encoding: checked.encoding)
    }

    /// An oversized draft bypasses the editor. Apply the same destination
    /// checks without loading its source or resolving its untrusted path hint.
    static func prepareExport(_ draft: DraftRecoverySnapshot, to url: URL,
                              among sessions: [EditorSession]) throws -> DocumentExport {
        let target = try LocalDocumentURL.destination(url, followingFinalLink: false)
        guard !LocalDocumentURL.matches(target, path: draft.originPath) else {
            throw DocumentOperationError.originalDestination
        }
        if let other = owner(of: target, among: sessions) {
            throw DocumentOperationError.openDestination(other.name)
        }
        return DocumentExport(text: draft.text, url: target, encoding: draft.encodingHint ?? .utf8)
    }
}

struct DocumentExport: Sendable {
    let text: String
    let url: URL
    let encoding: TextFileEncoding

    func write() throws {
        try DocumentFile.exportCopy(text, toConfirmedURL: url, encoding: encoding)
    }
}
