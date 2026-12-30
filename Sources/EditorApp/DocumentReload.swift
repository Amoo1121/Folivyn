import AppKit
import EditorCore

/// Captured before the discard/copy prompt. A decision about one working
/// buffer cannot replace later edits, even if they normalize to the same text.
@MainActor
final class DocumentReload {
    typealias Reader = @Sendable (LoadedTextFile) throws -> FileOpeningDecision
    enum Outcome { case applied, needsPreview, failed(Error) }

    private weak var session: EditorSession?
    private let original: LoadedTextFile
    private let revision: UInt64
    private let working: SavedText
    private typealias Read = (decision: FileOpeningDecision, selection: ReloadSelection?)
    private var worker: Task<Read, Error>?
    private(set) var cancelled = false

    init?(_ session: EditorSession) {
        guard DocumentOperations.isReady(session), session.reloadRequest == nil,
              let original = session.file else { return nil }
        self.session = session
        self.original = original
        revision = session.revision
        working = SavedText(session.textView.string)
    }

    private func stillCurrent(_ session: EditorSession) -> Bool {
        guard !cancelled, DocumentOperations.isReady(session),
              session.file?.diskSnapshot == original.diskSnapshot, session.revision == revision,
              let storage = session.textView.textStorage else { return false }
        return working.matches(storage)
    }

    /// Confirmation and any requested copy have completed. Keep editing
    /// available, and accept the result only in the unchanged, active tab.
    @discardableResult
    func start(reader: @escaping Reader = { try FileOpeningDecision.reload($0) },
               isEligible: @escaping @MainActor () -> Bool,
               complete: @escaping @MainActor (Outcome) -> Void) -> Bool {
        guard let session, session.reloadRequest == nil, stillCurrent(session), isEligible() else { return false }
        session.reloadRequest = self
        let original = self.original
        let index = session.lineRuler.indexForReload
        let source = working.string
        let task = Task.detached(priority: .userInitiated) { () throws -> Read in
            try Task.checkCancellation()
            let decision = try reader(original)
            guard case .editable(let file, _) = decision else { return (decision, nil) }
            try Task.checkCancellation()
            return (decision, ReloadSelection(from: source, index: index, to: file.text))
        }
        worker = task
        session.changed?(.presentation)
        Task { @MainActor [weak self, weak session] in
            let result = await task.result
            guard let self, let session, session.reloadRequest === self else { return }
            self.worker = nil
            session.reloadRequest = nil
            guard self.stillCurrent(session), isEligible() else { session.changed?(.presentation); return }
            switch result {
            case .success((let decision, _)) where decision.url != original.url:
                session.changed?(.presentation)
                complete(.failed(DocumentFileError.externalConflict(original.url)))
            case .success((.editable(let file, let horizontal), let selection)):
                session.reload(file, longLines: horizontal, placement: selection)
                complete(.applied)
            case .success((.preview, _)):
                session.changed?(.presentation)
                complete(.needsPreview)
            case .success((.imported, _)):
                session.changed?(.presentation)
                complete(.failed(DocumentFileError.unsupportedEncoding))
            case .failure(let error):
                session.changed?(.presentation)
                complete(.failed(error))
            }
        }
        return true
    }

    func cancel() {
        cancelled = true
        worker?.cancel()
        worker = nil
        guard let session, session.reloadRequest === self else { return }
        session.reloadRequest = nil
    }
}
