import AppKit
import EditorCore

/// One active write per file tab. Supersede only an unstarted request, never
/// read more recent text on completion and never send TextKit storage to a worker.
@MainActor
final class DocumentSave {
    typealias Writer = @Sendable (String, LoadedTextFile) throws -> LoadedTextFile
    private let writer: Writer
    private weak var session: EditorSession?
    private var pending: String?
    private var worker: Task<LoadedTextFile, Error>?
    private var completion: Task<Bool, Never>?
    private var succeeded = false
    private(set) var isCancelling = false

    private init(session: EditorSession, writer: @escaping Writer) {
        self.session = session
        self.writer = writer
    }

    @discardableResult
    static func submit(_ session: EditorSession, among sessions: [EditorSession],
                       writer: @escaping Writer = { text, original in
                           try DocumentFile.save(text, toConfirmedURL: original.url, encoding: original.encoding,
                                                 expectedSnapshot: original.diskSnapshot)
                       }, finished: @escaping @MainActor () -> Void = {},
                       failure: @escaping @MainActor (Error) -> Void) -> Bool {
        guard let file = session.file, DocumentOperations.canCapture(session),
              sessions.contains(where: { $0 === session }),
              !sessions.contains(where: { $0 !== session && $0.documentURL == file.url }) else { return false }
        let snapshot = SavedText(session.textView.string).string
        if let active = session.saveRequest {
            guard !active.isCancelling else { return false }
            active.pending = snapshot
            return true
        }
        session.reloadRequest?.cancel()
        let request = DocumentSave(session: session, writer: writer)
        session.saveRequest = request
        request.completion = Task { @MainActor in
            let saved = await request.write(snapshot, original: file, failure: failure)
            if saved { finished() }
            return saved
        }
        session.changed?()
        return true
    }

    private func write(_ first: String, original: LoadedTextFile,
                       failure: @MainActor (Error) -> Void) async -> Bool {
        var text = first
        var file = original
        defer { completion = nil }
        while true {
            guard session?.saveRequest === self else { return false }
            if Task.isCancelled {
                session?.saveRequest = nil
                session?.recoveryChanged?()
                session?.changed?()
                return false
            }
            let job = Task.detached(priority: .userInitiated) { [writer, text, file] in
                try Task.checkCancellation()
                return try writer(text, file)
            }
            worker = job
            let result = await job.result
            worker = nil
            guard let session, session.saveRequest === self else { return false }
            switch result {
            case .success(let saved):
                // Adopt the bytes actually written. acceptSaved compares the
                // live text with that baseline and reschedules draft recovery.
                if pending == nil { session.saveRequest = nil }
                session.acceptSaved(saved)
                guard let next = pending else { succeeded = !isCancelling; return succeeded }
                pending = nil
                text = next
                file = saved
            case .failure(let error):
                pending = nil
                session.saveRequest = nil
                if case DocumentFileError.externalConflict = error { session.diskChanged = true }
                session.recoveryChanged?()
                session.changed?()
                if !(error is CancellationError) { failure(error) }
                return false
            }
        }
    }

    /// A close or termination request waits through *all* queued snapshots.
    /// A failure or cancellation always cancels that close.
    func finish() async -> Bool { await completion?.value ?? succeeded }

    /// Capture synchronously so an error that completes before the close
    /// task starts cannot silently turn into a successful quit.
    struct Pending {
        private let writes: [DocumentSave]
        @MainActor init(in sessions: [EditorSession]) {
            writes = sessions.compactMap(\.saveRequest)
        }
        var isEmpty: Bool { writes.isEmpty }
        @MainActor func finish() async -> Bool {
            for write in writes where !(await write.finish()) { return false }
            return true
        }
    }

    func cancel() {
        isCancelling = true
        pending = nil
        worker?.cancel()
        completion?.cancel()
        session?.changed?()
    }
}
